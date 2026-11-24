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

	MetalArgumentPair *albedoTextures;
	MetalArgumentPair *albedoTexturesForAlphaTest;
	MetalArgumentPair *normalMaps;
	MetalArgumentPair *emissionMaps;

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
	
	albedoTextures = [_pipeline argumentPairWithFunction:function
											 bufferIndex:DiffuseKernelAlbedoTexturesIndex
												   label:@"DiffusePass.albedoTextures"
											residencySet:_residencySet];

	normalMaps = [_pipeline argumentPairWithFunction:function
										 bufferIndex:DiffuseKernelNormalMapsIndex
											   label:@"DiffusePass.normalMaps"
										residencySet:_residencySet];

	emissionMaps = [_pipeline argumentPairWithFunction:function
										   bufferIndex:DiffuseKernelEmissionMapsIndex
												 label:@"DiffusePass.emissionMaps"
										  residencySet:_residencySet];

	id<MTLFunction> intersectionFunction = [_pipeline intersectionFunctionWithName:@"alphaTestIntersection"];
	if (!intersectionFunction) {
		return false;
	}

	albedoTexturesForAlphaTest = [_pipeline argumentPairWithFunction:intersectionFunction
														 bufferIndex:AlphaTestAlbedoTexturesIndex
															   label:@"DiffusePass.AlphaTest.albedoTextures"
														residencySet:_residencySet];

	pipelineState = [_pipeline computePipelineWithFunction:function
									  intersectionFunction:intersectionFunction
													 label:@"DiffusePass"];
	if (!pipelineState) {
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
	
	intersectionFunctionTable = [_pipeline intersectionFunctionTableForPipelineState:pipelineState
																intersectionFunction:intersectionFunction
																			   label:@"DiffusePass.intersectionFunctionTable"];
	[_residencySet addAllocation:intersectionFunctionTable];
	
	return true;
}

-(void)setLightSourcesBuffer:(id<MTLBuffer>)newBuffer {
	if (lightSourcesBuffer) [_residencySet removeAllocation:lightSourcesBuffer];
	lightSourcesBuffer = newBuffer;
	[_residencySet addAllocation:lightSourcesBuffer];
	[_residencySet commit];
}

- (void) populateTextureArgumentBuffers {
	for (NSUInteger i = 0; i < _textureManager.textureIDs.count; i++) {
		NSString *textureID = _textureManager.textureIDs[i];
		id<MTLTexture> albedoTexture = _textureManager.albedoTextures[textureID];
		id<MTLTexture> normalMap = _textureManager.normalMaps[textureID];
		id<MTLTexture> emissionMap = _textureManager.emissionMaps[textureID];

		[albedoTextures.argumentEncoder setTexture:albedoTexture atIndex:i];
		[albedoTexturesForAlphaTest.argumentEncoder setTexture:albedoTexture atIndex:i];
		[normalMaps.argumentEncoder setTexture:normalMap atIndex:i];
		[emissionMaps.argumentEncoder setTexture:emissionMap atIndex:i];

		[_residencySet addAllocation:albedoTexture];
		[_residencySet addAllocation:normalMap];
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
	[intersectionFunctionTable setBuffer:albedoTexturesForAlphaTest.argumentBuffer offset:0 atIndex:AlphaTestAlbedoTexturesIndex];
	[argumentTable setResource:intersectionFunctionTable.gpuResourceID atBufferIndex:DiffuseKernelIntersectionFunctionTableIndex];

	[argumentTable setAddress:_uniformsBuffer.gpuAddress atIndex:DiffuseKernelUniformsIndex];
	[argumentTable setAddress:_geometryManager.perInstanceDataBuffer.gpuAddress atIndex:DiffuseKernelPerInstanceDataIndex];
	[argumentTable setAddress:albedoTextures.argumentBuffer.gpuAddress atIndex:DiffuseKernelAlbedoTexturesIndex];
	[argumentTable setAddress:normalMaps.argumentBuffer.gpuAddress atIndex:DiffuseKernelNormalMapsIndex];
	[argumentTable setAddress:emissionMaps.argumentBuffer.gpuAddress atIndex:DiffuseKernelEmissionMapsIndex];
	[argumentTable setAddress:lightSourcesBuffer.gpuAddress atIndex:DiffuseKernelLightSourcesIndex];

	if (_view.frameNumber % 2 == 0) {
		[argumentTable setAddress:reservoirBufferA.gpuAddress atIndex:DiffuseKernelPreviousReservoirIndex];
		[argumentTable setAddress:reservoirBufferB.gpuAddress atIndex:DiffuseKernelCurrentReservoirIndex];
	} else {
		[argumentTable setAddress:reservoirBufferB.gpuAddress atIndex:DiffuseKernelPreviousReservoirIndex];
		[argumentTable setAddress:reservoirBufferA.gpuAddress atIndex:DiffuseKernelCurrentReservoirIndex];
	}

	[argumentTable setTexture:_initialRender.motionTexture.gpuResourceID atIndex:DiffuseKernelMotionTextureIndex];
	[argumentTable setTexture:_outputTexture.gpuResourceID atIndex:DiffuseKernelOutImageIndex];
	[encoder setArgumentTable:argumentTable];
	
	MTLSize threadsPerGrid = MTLSizeMake(_outputTexture.width, _outputTexture.height, 1);
	[encoder dispatchThreads:threadsPerGrid threadsPerThreadgroup:[_pipeline getThreadsPerThreadgroupForPipeline:pipelineState]];

	for (id<MTLFence> fence in _fencesToUpdate) [encoder updateFence:fence afterEncoderStages:MTLStageDispatch];

	[encoder endEncoding];
}

@end
