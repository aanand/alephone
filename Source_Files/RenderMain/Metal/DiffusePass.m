//
//  DiffusePass.m
//  AlephOne
//
//  Created by Aanand Prasad on 01/11/2026.
//

#import "DiffusePass.h"
#import "Common.h"

@implementation DiffusePass
{
	id<MTLComputePipelineState> pipelineState;
	id<MTL4ArgumentTable> argumentTable;
	id<MTLIntersectionFunctionTable> intersectionFunctionTable;

	id<MTLArgumentEncoder> albedoTextureArgumentEncoder;
	id<MTLArgumentEncoder> emissionMapArgumentEncoder;

	id<MTLBuffer> albedoTextureArgumentBuffer;
	id<MTLBuffer> emissionMapArgumentBuffer;

	id<MTLBuffer> reservoirBufferA;
	id<MTLBuffer> reservoirBufferB;

	id<MTLBuffer> lightSourcesBuffer;
}

-(void)dealloc {
	if (_pipeline && _residencySet) {
		[_pipeline.commandQueue removeResidencySet:_residencySet];
	}
}

-(bool)compile {
	NSError *error;
	
	MTLResidencySetDescriptor *rsDesc = [MTLResidencySetDescriptor new];
	rsDesc.label = @"[DiffusePass] residencySet";
	_residencySet = [_pipeline.device newResidencySetWithDescriptor:rsDesc error:&error];
	if (error) {
		NSLog(@"%@", error);
		return false;
	}
	[_pipeline.commandQueue addResidencySet:_residencySet];

	if (![self compilePipeline]) {
		return false;
	}
	
	NSAssert(_uniformsBuffer != nil, @"uniformsBuffer is not set");
	[_residencySet addAllocation:_uniformsBuffer];

	NSAssert(_geometryManager.perInstanceDataBuffer != nil, @"perInstanceDataBuffer is not set");
	NSAssert(_geometryManager.topLevelIAS != nil, @"topLevelIAS is not set");
	[_residencySet addAllocation:_geometryManager.perInstanceDataBuffer];
	[_residencySet addAllocation:_geometryManager.topLevelIAS];
	
	NSAssert(_initialRender.diffuseAlbedoTexture != nil, @"diffuseAlbedoTexture is not set");
	[_residencySet addAllocation:_initialRender.diffuseAlbedoTexture];
	NSAssert(_initialRender.normalTexture != nil, @"normalTexture is not set");
	[_residencySet addAllocation:_initialRender.normalTexture];
	NSAssert(_initialRender.depthTexture != nil, @"depthTexture is not set");
	[_residencySet addAllocation:_initialRender.depthTexture];
	NSAssert(_initialRender.motionTexture != nil, @"motionTexture is not set");
	[_residencySet addAllocation:_initialRender.motionTexture];

	NSUInteger numPixels = _view.viewportSize.x * _view.viewportSize.y;
	reservoirBufferA = [_pipeline.device newBufferWithLength:sizeof(Reservoir) * numPixels options:MTLResourceStorageModeShared];
	reservoirBufferA.label = @"[DiffusePass] Reservoir buffer A";
	reservoirBufferB = [_pipeline.device newBufferWithLength:sizeof(Reservoir) * numPixels options:MTLResourceStorageModeShared];
	reservoirBufferB.label = @"[DiffusePass] Reservoir buffer B";
	[_residencySet addAllocation:reservoirBufferA];
	[_residencySet addAllocation:reservoirBufferB];
	Reservoir *aContents = (Reservoir*)reservoirBufferA.contents;
	Reservoir *bContents = (Reservoir*)reservoirBufferB.contents;
	for (NSUInteger i = 0; i < numPixels; i++) {
		aContents[i] = (Reservoir){};
		bContents[i] = (Reservoir){};
	}

	MTLTextureDescriptor *tDesc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:RayTracingPixelFormat
																						width:_view.viewportSize.x
																					   height:_view.viewportSize.y
																					mipmapped:NO];
	tDesc.storageMode = MTLStorageModePrivate;
	tDesc.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite;
	_outputTexture = [_pipeline.device newTextureWithDescriptor:tDesc];
	_outputTexture.label = @"[DiffusePass] Output";
	[_residencySet addAllocation:_outputTexture];

	[_residencySet commit];
	
	return true;
}

- (bool) compilePipeline {
	NSError *error;
	id<MTLFunction> function = [_pipeline.defaultLibrary newFunctionWithName:@"reSTIR"];
	
	emissionMapArgumentEncoder = [function newArgumentEncoderWithBufferIndex:DiffuseKernelEmissionMapsIndex];
	emissionMapArgumentEncoder.label = @"[DiffusePass] emissionMapArgumentEncoder";
	emissionMapArgumentBuffer = [_pipeline.device newBufferWithLength:emissionMapArgumentEncoder.encodedLength
														   options:MTLResourceStorageModeShared];
	emissionMapArgumentBuffer.label = @"[DiffusePass] emissionMapArgumentBuffer";
	[emissionMapArgumentEncoder setArgumentBuffer:emissionMapArgumentBuffer offset:0];
	[_residencySet addAllocation:emissionMapArgumentBuffer];

	MTLIntersectionFunctionDescriptor *intersectionFuncDesc = [MTLIntersectionFunctionDescriptor new];
	intersectionFuncDesc.name = @"alphaTestIntersection";
	
	id<MTLFunction> intersectionFunction = [_pipeline.defaultLibrary newIntersectionFunctionWithDescriptor:intersectionFuncDesc
																					error:&error];
	
	if (error) {
		NSLog(@"%@", error);
		return false;
	}
	
	albedoTextureArgumentEncoder = [intersectionFunction newArgumentEncoderWithBufferIndex:AlphaTestAlbedoTexturesIndex];
	albedoTextureArgumentEncoder.label = @"[DiffusePass] albedoTextureArgumentEncoder";
	albedoTextureArgumentBuffer = [_pipeline.device newBufferWithLength:albedoTextureArgumentEncoder.encodedLength
															   options:MTLResourceStorageModeShared];
	albedoTextureArgumentBuffer.label = @"[DiffusePass] albedoTextureArgumentBuffer";
	[albedoTextureArgumentEncoder setArgumentBuffer:albedoTextureArgumentBuffer offset:0];
	[_residencySet addAllocation:albedoTextureArgumentBuffer];

	MTLLinkedFunctions *linkedFunctions = [MTLLinkedFunctions new];
	linkedFunctions.functions = @[ intersectionFunction ];

	MTLComputePipelineDescriptor *pipelineDesc = [MTLComputePipelineDescriptor new];
	pipelineDesc.computeFunction = function;
	pipelineDesc.linkedFunctions = linkedFunctions;
	pipelineDesc.maxCallStackDepth = 4;
	pipelineDesc.label = @"DiffusePass";

	pipelineState = [_pipeline.device newComputePipelineStateWithDescriptor:pipelineDesc
																	options:MTLPipelineOptionNone
																 reflection:nil
																	  error:&error];
	
	if (error) {
		NSLog(@"%@", error);
		return false;
	}

	MTL4ArgumentTableDescriptor *atDesc = [MTL4ArgumentTableDescriptor new];
	atDesc.maxBufferBindCount = DiffuseKernel_NumBuffers;
	atDesc.maxTextureBindCount = DiffuseKernel_NumTextures;
	atDesc.label = @"[DiffusePass] argumentTable";
	argumentTable = [_pipeline.device newArgumentTableWithDescriptor:atDesc error:&error];
	
	if (error) {
		NSLog(@"%@", error);
		return false;
	}
	
	MTLIntersectionFunctionTableDescriptor *intersectionFuncTableDesc = [MTLIntersectionFunctionTableDescriptor intersectionFunctionTableDescriptor];
	intersectionFuncTableDesc.functionCount = 1;
	
	intersectionFunctionTable = [pipelineState newIntersectionFunctionTableWithDescriptor:intersectionFuncTableDesc];
	if (!intersectionFunctionTable) {
		NSLog(@"Failed to create intersection function table");
		return nil;
	}
	intersectionFunctionTable.label = @"[DiffusePass] intersectionFunctionTable";
	[_residencySet addAllocation:intersectionFunctionTable];

	id<MTLFunctionHandle> intersectionFunctionHandle = [pipelineState functionHandleWithFunction:intersectionFunction];
	if (!intersectionFunctionHandle) {
		NSLog(@"Failed to get function handle");
		return nil;
	}
	
	[intersectionFunctionTable setFunction:intersectionFunctionHandle atIndex:0];
	
	return true;
}

-(void)setLightSourcesBuffer:(id<MTLBuffer>)newBuffer {
	if (lightSourcesBuffer) [_residencySet removeAllocation:lightSourcesBuffer];
	lightSourcesBuffer = newBuffer;
	[_residencySet addAllocation:lightSourcesBuffer];
	[_residencySet commit];
}

- (void) populateTextureArgumentBuffers {
	[albedoTextureArgumentEncoder setArgumentBuffer:albedoTextureArgumentBuffer offset:0];
	[emissionMapArgumentEncoder setArgumentBuffer:emissionMapArgumentBuffer offset:0];

	for (NSUInteger i = 0; i < _textureManager.textureIDs.count; i++) {
		NSString *textureID = _textureManager.textureIDs[i];
		id<MTLTexture> albedoTexture = _textureManager.albedoTextures[textureID];
		id<MTLTexture> emissionMap = _textureManager.emissionMaps[textureID];

		[albedoTextureArgumentEncoder setTexture:albedoTexture atIndex:i];
		[emissionMapArgumentEncoder setTexture:emissionMap atIndex:i];

		[_residencySet addAllocation:albedoTexture];
		[_residencySet addAllocation:emissionMap];
	}

	[_residencySet commit];
}

-(void) encode
{
	[self populateTextureArgumentBuffers];

	id<MTL4ComputeCommandEncoder> encoder = [_pipeline.commandBuffer computeCommandEncoder];
	if (!encoder) {
		NSLog(@"Failed to create compute command encoder");
		return;
	}
	encoder.label = [NSString stringWithFormat:@"Diffuse pass (frame %llu)", _view.frameNumber];
	
	[encoder setComputePipelineState:pipelineState];

	for (id<MTLFence> fence in _fencesToAwait) [encoder waitForFence:fence beforeEncoderStages:MTLStageDispatch];

	[argumentTable setResource:_geometryManager.topLevelIAS.gpuResourceID atBufferIndex:DiffuseKernelAccelerationStructureIndex];
	
	[intersectionFunctionTable setBuffer:_geometryManager.perInstanceDataBuffer offset:0 atIndex:AlphaTestPerInstanceDataIndex];
	[intersectionFunctionTable setBuffer:albedoTextureArgumentBuffer offset:0 atIndex:AlphaTestAlbedoTexturesIndex];
	[argumentTable setResource:intersectionFunctionTable.gpuResourceID atBufferIndex:DiffuseKernelIntersectionFunctionTableIndex];

	[argumentTable setAddress:_uniformsBuffer.gpuAddress atIndex:DiffuseKernelUniformsIndex];
	[argumentTable setAddress:_geometryManager.perInstanceDataBuffer.gpuAddress atIndex:DiffuseKernelPerInstanceDataIndex];
	[argumentTable setAddress:emissionMapArgumentBuffer.gpuAddress atIndex:DiffuseKernelEmissionMapsIndex];
	[argumentTable setAddress:lightSourcesBuffer.gpuAddress atIndex:DiffuseKernelLightSourcesIndex];

	if (_view.frameNumber % 2 == 0) {
		[argumentTable setAddress:reservoirBufferA.gpuAddress atIndex:DiffuseKernelPreviousReservoirIndex];
		[argumentTable setAddress:reservoirBufferB.gpuAddress atIndex:DiffuseKernelCurrentReservoirIndex];
	} else {
		[argumentTable setAddress:reservoirBufferB.gpuAddress atIndex:DiffuseKernelPreviousReservoirIndex];
		[argumentTable setAddress:reservoirBufferA.gpuAddress atIndex:DiffuseKernelCurrentReservoirIndex];
	}

	[argumentTable setTexture:_initialRender.diffuseAlbedoTexture.gpuResourceID atIndex:DiffuseKernelAlbedoTextureIndex];
	[argumentTable setTexture:_initialRender.normalTexture.gpuResourceID atIndex:DiffuseKernelNormalTextureIndex];
	[argumentTable setTexture:_initialRender.depthTexture.gpuResourceID atIndex:DiffuseKernelDepthTextureIndex];
	[argumentTable setTexture:_initialRender.motionTexture.gpuResourceID atIndex:DiffuseKernelMotionTextureIndex];
	[argumentTable setTexture:_outputTexture.gpuResourceID atIndex:DiffuseKernelOutImageIndex];
	[encoder setArgumentTable:argumentTable];
	
	NSUInteger w = pipelineState.threadExecutionWidth;
	NSUInteger h = pipelineState.maxTotalThreadsPerThreadgroup / w;
	MTLSize threadsPerThreadgroup = MTLSizeMake( w, h, 1 );
	MTLSize threadsPerGrid = MTLSizeMake(_outputTexture.width, _outputTexture.height, 1);
	[encoder dispatchThreads:threadsPerGrid threadsPerThreadgroup:threadsPerThreadgroup];
	
	for (id<MTLFence> fence in _fencesToUpdate) [encoder updateFence:fence afterEncoderStages:MTLStageDispatch];

	[encoder endEncoding];
}

@end
