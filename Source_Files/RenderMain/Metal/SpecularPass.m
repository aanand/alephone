//
//  SpecularPass.m
//  AlephOne
//
//  Created by Aanand Prasad on 11/11/2026.
//

#import "SpecularPass.h"

// FIXME: this is highly duplicative with the diffuse pass - factor some stuff out?

@implementation SpecularPass
{
	id<MTLComputePipelineState> pipelineState;
	id<MTL4ArgumentTable> argumentTable;
	id<MTLIntersectionFunctionTable> intersectionFunctionTable;

	id<MTLArgumentEncoder> albedoTextureArgumentEncoder;
	id<MTLArgumentEncoder> emissionMapArgumentEncoder;

	id<MTLBuffer> albedoTextureArgumentBuffer;
	id<MTLBuffer> emissionMapArgumentBuffer;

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
	rsDesc.label = @"[SpecularPass] residencySet";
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
	
	NSAssert(_initialRender.normalTexture != nil, @"normalTexture is not set");
	[_residencySet addAllocation:_initialRender.normalTexture];

	MTLTextureDescriptor *tDesc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:RayTracingPixelFormat
																						width:_view.viewportSize.x
																					   height:_view.viewportSize.y
																					mipmapped:NO];
	tDesc.storageMode = MTLStorageModePrivate;
	tDesc.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite;
	_outputTexture = [_pipeline.device newTextureWithDescriptor:tDesc];
	_outputTexture.label = @"[SpecularPass] output";
	[_residencySet addAllocation:_outputTexture];

	[_residencySet commit];
	
	return true;
}

- (bool) compilePipeline {
	NSError *error;
	id<MTLFunction> function = [_pipeline.defaultLibrary newFunctionWithName:@"Specular"];
	
	emissionMapArgumentEncoder = [function newArgumentEncoderWithBufferIndex:SpecularKernelEmissionMapsIndex];
	emissionMapArgumentEncoder.label = @"[SpecularPass] emissionMapArgumentEncoder";
	emissionMapArgumentBuffer = [_pipeline.device newBufferWithLength:emissionMapArgumentEncoder.encodedLength
														   options:MTLResourceStorageModeShared];
	emissionMapArgumentBuffer.label = @"[SpecularPass] emissionMapArgumentBuffer";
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
	albedoTextureArgumentEncoder.label = @"[SpecularPass/AlphaTest] albedoTextureArgumentEncoder";
	albedoTextureArgumentBuffer = [_pipeline.device newBufferWithLength:albedoTextureArgumentEncoder.encodedLength
															   options:MTLResourceStorageModeShared];
	albedoTextureArgumentBuffer.label = @"[SpecularPass/AlphaTest] albedoTextureArgumentBuffer";
	[albedoTextureArgumentEncoder setArgumentBuffer:albedoTextureArgumentBuffer offset:0];
	[_residencySet addAllocation:albedoTextureArgumentBuffer];

	MTLLinkedFunctions *linkedFunctions = [MTLLinkedFunctions new];
	linkedFunctions.functions = @[ intersectionFunction ];

	MTLComputePipelineDescriptor *pipelineDesc = [MTLComputePipelineDescriptor new];
	pipelineDesc.computeFunction = function;
	pipelineDesc.linkedFunctions = linkedFunctions;
	pipelineDesc.maxCallStackDepth = 4;
	pipelineDesc.label = @"SpecularPass";
	
	pipelineState = [_pipeline.device newComputePipelineStateWithDescriptor:pipelineDesc
																	options:MTLPipelineOptionNone
																 reflection:nil
																	  error:&error];
	
	if (error) {
		NSLog(@"%@", error);
		return false;
	}

	MTL4ArgumentTableDescriptor *atDesc = [MTL4ArgumentTableDescriptor new];
	atDesc.maxBufferBindCount = SpecularKernel_NumBuffers;
	atDesc.maxTextureBindCount = SpecularKernel_NumTextures;
	atDesc.label = @"[SpecularPass] argumentTable";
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
	intersectionFunctionTable.label = @"[SpecularPass] intersectionFunctionTable";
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
	encoder.label = [NSString stringWithFormat:@"Specular pass (frame %llu)", _view.frameNumber];
	
	[encoder setComputePipelineState:pipelineState];
	
	for (id<MTLFence> fence in _fencesToAwait) [encoder waitForFence:fence beforeEncoderStages:MTLStageDispatch];

	[argumentTable setResource:_geometryManager.topLevelIAS.gpuResourceID atBufferIndex:SpecularKernelAccelerationStructureIndex];
	
	[intersectionFunctionTable setBuffer:_geometryManager.perInstanceDataBuffer offset:0 atIndex:AlphaTestPerInstanceDataIndex];
	[intersectionFunctionTable setBuffer:albedoTextureArgumentBuffer offset:0 atIndex:AlphaTestAlbedoTexturesIndex];
	[argumentTable setResource:intersectionFunctionTable.gpuResourceID atBufferIndex:SpecularKernelIntersectionFunctionTableIndex];

	[argumentTable setAddress:_uniformsBuffer.gpuAddress atIndex:SpecularKernelUniformsIndex];
	[argumentTable setAddress:_geometryManager.perInstanceDataBuffer.gpuAddress atIndex:SpecularKernelPerInstanceDataIndex];
	[argumentTable setAddress:emissionMapArgumentBuffer.gpuAddress atIndex:SpecularKernelEmissionMapsIndex];
	[argumentTable setAddress:lightSourcesBuffer.gpuAddress atIndex:SpecularKernelLightSourcesIndex];

	[argumentTable setTexture:_initialRender.normalTexture.gpuResourceID atIndex:SpecularKernelNormalTextureIndex];
	[argumentTable setTexture:_outputTexture.gpuResourceID atIndex:SpecularKernelOutImageIndex];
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
