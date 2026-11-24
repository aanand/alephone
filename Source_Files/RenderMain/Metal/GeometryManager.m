//
//  GeometryManager.m
//  AlephOne
//
//  Created by Aanand Prasad on 31/10/2026.
//

#import "GeometryManager.h"
#import "Common.h"
#import "IASManager.h"

const simd_float4x3 IDENTITY4x3 = {
	.columns = {
		{ 1.0, 0.0, 0.0 },
		{ 0.0, 1.0, 0.0 },
		{ 0.0, 0.0, 1.0 },
		{ 0.0, 0.0, 0.0 },
	}
};

const simd_float4x4 IDENTITY4x4 = {
	.columns = {
		{ 1.0, 0.0, 0.0, 0.0 },
		{ 0.0, 1.0, 0.0, 0.0 },
		{ 0.0, 0.0, 1.0, 0.0 },
		{ 0.0, 0.0, 0.0, 1.0 },
	}
};

simd_float4x4 fillOut(simd_float4x3 transform) {
	return (simd_float4x4){
		.columns = {
			simd_make_float4(transform.columns[0], 0.0),
			simd_make_float4(transform.columns[1], 0.0),
			simd_make_float4(transform.columns[2], 0.0),
			simd_make_float4(transform.columns[3], 1.0),
		},
	};
}

uint getMask(bool isEnabled, bool isTransparent) {
	if (!isEnabled) return MASK_NONE;

	uint mask = MASK_ENABLED;
	if (!isTransparent) mask |= MASK_SOLID;
	return mask;
}

@implementation GeometryManager
{
	MetalPipeline *_pipeline;

	uint32_t numInstances;

	Triangle staticTriangles[MAX_TRIANGLES], dynamicTriangles[MAX_TRIANGLES];
	uint32_t numStaticTriangles, numDynamicTriangles;
	
	// Geometry primitives that get reused across levels
	VerticalQuad *verticalQuadPrimitive;
	
	// Static geometry (walls, floors, ceilings)
	IASManager *staticIASManager;

	// Dynamic geometry (sprites, doors, platforms)
	IASManager *dynamicIASManager;
	NSMutableDictionary<NSNumber*, NSNumber*> *dynamicPolygonPrimitiveIndices;
		
	id<MTLBuffer> topLevelIASInstanceBuffer;
	MTL4InstanceAccelerationStructureDescriptor *topLevelIASDescriptor;
	
	id<MTLBuffer> scratchBuffer;
	id<MTLResidencySet> _residencySet;
	
	NSMutableDictionary<NSNumber*, MetalPolygon*> *dynamicPolygons;
	NSMutableDictionary<NSNumber*, MetalWall*> *dynamicWalls;
	NSMutableDictionary<NSNumber*, MetalSprite*> *sprites;
}

-(instancetype)initWithPipeline:(MetalPipeline *)pipeline {
	if (self = [super init]) {
		_pipeline = pipeline;

		NSError *error;
		
		MTLResidencySetDescriptor *residencySetDescriptor = [MTLResidencySetDescriptor new];
		residencySetDescriptor.label = @"[GeometryManager] residencySet";
		_residencySet = [_pipeline.device newResidencySetWithDescriptor:residencySetDescriptor
																  error:&error];

		if (error) {
			NSLog(@"%@", error);
			assert(_residencySet);
			return nil;
		}
		
		[_pipeline.commandQueue addResidencySet:_residencySet];
	}
	return self;
}

-(void)dealloc {
	if (_pipeline && _residencySet) {
		[_pipeline.commandQueue removeResidencySet:_residencySet];
	}
}

-(bool)compile {
	NSError *error;
	staticIASManager = [[IASManager alloc] initWithPipeline:_pipeline
								   primitiveDataElementSize:sizeof(RayTracingData)
													  label:@"staticIASManager"
													  error:&error];
	if (!staticIASManager) {
		NSLog(@"Failed to create staticIASManager: %@", error);
		return false;
	}

	dynamicIASManager = [[IASManager alloc] initWithPipeline:_pipeline
									primitiveDataElementSize:sizeof(RayTracingData)
													   label:@"dynamicIASManager"
													   error:&error];
	if (!dynamicIASManager) {
		NSLog(@"Failed to create dynamicIASManager: %@", error);
		return false;
	}
	
	_rasterizerVertexBuffer = [_pipeline.device newBufferWithLength:(sizeof(WorldVertex) * MAX_TRIANGLES * 3) options:MTLResourceStorageModeShared];
	_rasterizerVertexBuffer.label = @"Triangle vertices";

	_perInstanceDataBuffer = [_pipeline.device newBufferWithLength:(sizeof(RayTracingData) * MAX_INSTANCES) options:MTLResourceStorageModeShared];
	_perInstanceDataBuffer.label = @"Per-instance data";
	
	[self initializeTopLevelIAS];
	
	scratchBuffer = [_pipeline.device newBufferWithLength:(100*1024) options:MTLResourceStorageModePrivate];
	scratchBuffer.label = @"[GeometryManager] scratchBuffer";
	[_residencySet addAllocation:scratchBuffer];
	
	[_residencySet commit];

	return true;
}

-(void)startUpdatingAllGeometry {
	numStaticTriangles = 0;
	numDynamicTriangles = 0;

	dynamicPolygonPrimitiveIndices = [NSMutableDictionary dictionary];
	numInstances = 0;
	
	dynamicPolygons = [NSMutableDictionary dictionary];
	dynamicWalls = [NSMutableDictionary dictionary];
	sprites = [NSMutableDictionary dictionary];
	
	if (!verticalQuadPrimitive) {
		// spriteQuad initializes exactly once and is reused across frames + level changes
		verticalQuadPrimitive = [[VerticalQuad alloc] init];
	}

	[staticIASManager clearGeometry];
	[dynamicIASManager clearGeometry];
	[dynamicIASManager addPrimitive:verticalQuadPrimitive];
}

-(void)finishUpdatingAllGeometry {
	[self writeStaticTrianglesToVertexBuffer];
	[self writeDynamicTrianglesToVertexBuffer];
	[self writeStaticTrianglesToIAS];

	[staticIASManager commitGeometry];
	[dynamicIASManager commitGeometry];
}

-(void)encodeBuildCommandsForAllGeometry {
	[self buildAccelerationStructureWithChangesTo:@[staticIASManager, dynamicIASManager]
						  primitiveDataHasChanged:YES
											label:@"Full IAS build"];
}

-(void)startUpdatingDynamicGeometry {
	numDynamicTriangles = 0;
	numInstances = 0;

	[dynamicIASManager clearInstances];
}

-(void)finishUpdatingDynamicGeometry {
	[self writeDynamicTrianglesToVertexBuffer];
	[dynamicIASManager commitInstances];
}

-(void)encodeBuildCommandsForDynamicGeometry {
	[self buildAccelerationStructureWithChangesTo:@[dynamicIASManager]
						  primitiveDataHasChanged:NO
											label:[NSString stringWithFormat:@"Dynamic IAS build (frame #%llu)", _view.frameNumber]];
}

- (NSUInteger) numRasterizerTriangles {
	return numStaticTriangles + numDynamicTriangles;
}

- (void)addStaticTriangle:(Triangle)triangle {
	staticTriangles[numStaticTriangles] = triangle;
	numStaticTriangles++;
	assert(self.numRasterizerTriangles < MAX_TRIANGLES);
}

- (void)addDynamicTriangle:(Triangle)triangle {
	dynamicTriangles[numDynamicTriangles] = triangle;
	numDynamicTriangles++;
	assert(self.numRasterizerTriangles < MAX_TRIANGLES);
}

- (void)writeStaticTrianglesToVertexBuffer {
	WorldVertex *target = _rasterizerVertexBuffer.contents;
	for (int i=0; i<numStaticTriangles; i++) {
		target[i*3+0] = staticTriangles[i].v0;
		target[i*3+1] = staticTriangles[i].v1;
		target[i*3+2] = staticTriangles[i].v2;
	}
}

- (void)writeDynamicTrianglesToVertexBuffer {
	WorldVertex *target = _rasterizerVertexBuffer.contents;
	for (int i=0; i<numDynamicTriangles; i++) {
		target[(numStaticTriangles+i)*3+0] = dynamicTriangles[i].v0;
		target[(numStaticTriangles+i)*3+1] = dynamicTriangles[i].v1;
		target[(numStaticTriangles+i)*3+2] = dynamicTriangles[i].v2;
	}
}

- (void)addStaticPolygon:(MetalPolygon *)polygon {
	[polygon eachTriangle:^(Triangle triangle) {
		[self addStaticTriangle:triangle];
	}];
}

- (void)addStaticWall:(MetalWall *)wall {
	[wall eachTriangle:^(Triangle triangle) {
		[self addStaticTriangle:triangle];
	}];
}

- (uint32_t)addInstanceData:(RayTracingData)instanceData {
	// Purposefully skip index 0, which is shorthand for "use the per-primitive data"
	uint32_t instanceID = ++numInstances;
	assert(numInstances < MAX_INSTANCES);
	*(RayTracingData*)(_perInstanceDataBuffer.contents + sizeof(RayTracingData)*instanceID) = instanceData;
	return instanceID;
}

-(void)addDynamicPolygon:(MetalPolygon *)polygon enabled:(BOOL)isEnabled {
	[polygon eachTriangle:^(Triangle triangle) {
		[self addDynamicTriangle:triangle];
	}];
	
	int ID = polygon.index * MetalPolygon_NumTypes + polygon.type;
	NSNumber *key = [NSNumber numberWithInt:ID];

	NSNumber *primitiveIdx = [dynamicPolygonPrimitiveIndices objectForKey:key];
	if (primitiveIdx == nil) {
		id<ASTrianglePrimitive> primitive = [polygon primitiveForTextureIDs:_textureManager.textureIDs];
		primitiveIdx = [NSNumber numberWithUnsignedLong:[dynamicIASManager addPrimitive:primitive]];
		[dynamicPolygonPrimitiveIndices setObject:primitiveIdx forKey:key];
	}
	
	MetalPolygon *previous = dynamicPolygons[key];
	simd_float4x4 transformToPreviousPosition = (previous == nil) ? IDENTITY4x4 : fillOut([polygon transformToPreviousPosition:previous]);
	dynamicPolygons[key] = polygon;

	RayTracingData instanceData = {
		.surface = polygon.surface,
		.transformToPreviousPosition = transformToPreviousPosition,
	};
	for (int i = 0; i < polygon.vertexCount; i++) {
		instanceData.uv[i] = polygon.uv[i];
	}
	
	uint32_t instanceID = [self addInstanceData:instanceData];

	[dynamicIASManager addInstanceOfPrimitive:primitiveIdx.unsignedLongValue
								withTransform:polygon.instanceTransform
								   instanceID:instanceID
										 mask:getMask(isEnabled, polygon.surface.material.isRefractive)];
}

-(void)addDynamicWall:(MetalWall *)wall enabled:(BOOL)isEnabled {
	[wall eachTriangle:^(Triangle triangle) {
		[self addDynamicTriangle:triangle];
	}];
	
	int ID = wall.index * MetalWall_NumTypes + wall.type;
	NSNumber *key = [NSNumber numberWithInt:ID];

	MetalWall *previous = dynamicWalls[key];
	simd_float4x4 transformToPreviousPosition = (previous == nil) ? IDENTITY4x4 : fillOut([wall transformToPreviousPosition:previous]);
	dynamicWalls[key] = wall;

	RayTracingData instanceData = {
		.surface = wall.surface,
		.transformToPreviousPosition = transformToPreviousPosition,
	};
	instanceData.uv[0] = wall.uv.columns[0];
	instanceData.uv[1] = wall.uv.columns[1];
	instanceData.uv[2] = wall.uv.columns[2];
	instanceData.uv[3] = wall.uv.columns[3];

	uint32_t instanceID = [self addInstanceData:instanceData];

	[dynamicIASManager addInstanceOfPrimitive:0 // verticalQuadPrimitive
								withTransform:wall.instanceTransform
								   instanceID:instanceID
										 mask:getMask(isEnabled, wall.surface.material.isRefractive)];
}

- (void) updateSprite:(MetalSprite *)sprite {
	[sprite eachTriangle:^(Triangle triangle) {
		[self addDynamicTriangle:triangle];
	}];

	int ID = sprite.index;
	NSNumber *key = [NSNumber numberWithInt:ID];

	MetalSprite *previous = sprites[key];
	simd_float4x4 transformToPreviousPosition = (previous == nil) ? IDENTITY4x4 : fillOut([sprite transformToPreviousPosition:previous]);
	sprites[key] = sprite;
	
	RayTracingData instanceData = {
		.surface = sprite.surface,
		.transformToPreviousPosition = transformToPreviousPosition,
	};
	instanceData.uv[0] = sprite.uv.columns[0];
	instanceData.uv[1] = sprite.uv.columns[1];
	instanceData.uv[2] = sprite.uv.columns[2];
	instanceData.uv[3] = sprite.uv.columns[3];

	uint32_t instanceID = [self addInstanceData:instanceData];

	[dynamicIASManager addInstanceOfPrimitive:0 // verticalQuadPrimitive
								withTransform:sprite.instanceTransform
								   instanceID:instanceID
										 mask:getMask(true, sprite.surface.material.isRefractive)];
}


- (void) writeStaticTrianglesToIAS {
	NSUInteger trianglesPerBatch = 100;
	
	for (int b = 0; b < numStaticTriangles; b += trianglesPerBatch) {
		NSUInteger trianglesInBatch = MIN(trianglesPerBatch, numStaticTriangles - b);
		TriangleBatch *batch = [[TriangleBatch alloc] initWithTriangles:(staticTriangles + b)
														  triangleCount:trianglesInBatch];
		NSUInteger primitiveIdx = [staticIASManager addPrimitive:batch];

		[staticIASManager addInstanceOfPrimitive:primitiveIdx
								   withTransform:IDENTITY4x3
									  instanceID:0
											mask:getMask(true, false)];
	}
}

- (void) initializeTopLevelIAS {
	NSArray<IASManager*> *IASes = @[staticIASManager, dynamicIASManager];

	MTLIndirectAccelerationStructureInstanceDescriptor descriptors[IASes.count];

	for (int i = 0; i < IASes.count; i++) {
		descriptors[i] = (MTLIndirectAccelerationStructureInstanceDescriptor){};
		descriptors[i].accelerationStructureID = [IASes objectAtIndex:i].IASResourceID;
		descriptors[i].options = MTLAccelerationStructureInstanceOptionNone;
		descriptors[i].intersectionFunctionTableOffset = 0;
		descriptors[i].mask = 0xFF;
		descriptors[i].transformationMatrix.columns[0] = MTLPackedFloat3Make(1.0, 0.0, 0.0);
		descriptors[i].transformationMatrix.columns[1] = MTLPackedFloat3Make(0.0, 1.0, 0.0);
		descriptors[i].transformationMatrix.columns[2] = MTLPackedFloat3Make(0.0, 0.0, 1.0);
		descriptors[i].transformationMatrix.columns[3] = MTLPackedFloat3Make(0.0, 0.0, 0.0);
	}
	
	topLevelIASInstanceBuffer = [_pipeline.device newBufferWithBytes:&descriptors
													length:sizeof(MTLIndirectAccelerationStructureInstanceDescriptor) * IASes.count
												   options:MTLResourceStorageModeShared];
	topLevelIASInstanceBuffer.label = @"topLevelIASInstanceBuffer";
	
	topLevelIASDescriptor = [[MTL4InstanceAccelerationStructureDescriptor alloc] init];
	topLevelIASDescriptor.instanceCount = IASes.count;
	topLevelIASDescriptor.instanceDescriptorBuffer = MTL4BufferRangeMake(topLevelIASInstanceBuffer.gpuAddress, topLevelIASInstanceBuffer.length);
	
	_topLevelIAS = [_pipeline.device newAccelerationStructureWithDescriptor:topLevelIASDescriptor];
	_topLevelIAS.label = @"[GeometryManager] topLevelIAS";
	
	[_residencySet addAllocation:topLevelIASInstanceBuffer];
	[_residencySet addAllocation:_topLevelIAS];
}

- (void) buildAccelerationStructureWithChangesTo:(NSArray<IASManager*>*)iasManagers
						 primitiveDataHasChanged:(BOOL)primitiveDataHasChanged
										   label:(NSString*)label
{
	NSDate *startTime = [NSDate date];

	// Calculate largest scratch size needed
	NSMutableArray<MTL4AccelerationStructureDescriptor*> *allDescriptors = [NSMutableArray array];
	[allDescriptors addObject:topLevelIASDescriptor];
	for (IASManager *iasm in iasManagers) {
		[allDescriptors addObjectsFromArray:iasm.allASDescriptors];
	}
	
	NSUInteger scratchSize = 0;
	for (MTL4AccelerationStructureDescriptor *asd in allDescriptors) {
		NSUInteger primSize = [_pipeline.device accelerationStructureSizesWithDescriptor:asd].buildScratchBufferSize;
		if (primSize > scratchSize) {
			scratchSize = primSize;
		}
	}
	
	assert(scratchSize < scratchBuffer.length);
	
	id<MTL4ComputeCommandEncoder> encoder = [_pipeline.commandBuffer computeCommandEncoder];
	encoder.label = label;
	
	if (primitiveDataHasChanged) {
		for (IASManager *iasm in iasManagers) {
			[iasm encodeBuildCommandsForPASes:encoder
								scratchBuffer:MTL4BufferRangeMake(scratchBuffer.gpuAddress, scratchSize)];
		}
	}
	
	for (IASManager *iasm in iasManagers) {
		[iasm encodeBuildCommandsForIAS:encoder
						  scratchBuffer:MTL4BufferRangeMake(scratchBuffer.gpuAddress, scratchSize)];
	}

	[encoder buildAccelerationStructure:_topLevelIAS
							 descriptor:topLevelIASDescriptor
						  scratchBuffer:MTL4BufferRangeMake(scratchBuffer.gpuAddress, scratchSize)];

	for (id<MTLFence> fence in _fencesToUpdate) [encoder updateFence:fence afterEncoderStages:MTLStageAccelerationStructure];
	
	[encoder endEncoding];
}

@end
