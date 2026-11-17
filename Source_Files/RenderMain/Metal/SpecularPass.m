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

	MetalArgumentPair *albedoTextures;
	MetalArgumentPair *emissionMaps;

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
	
	emissionMaps = [_pipeline argumentPairWithFunction:function
										   bufferIndex:SpecularKernelEmissionMapsIndex
												 label:@"SpecularPass.emissionMaps"
										  residencySet:_residencySet];

	id<MTLFunction> intersectionFunction = [_pipeline intersectionFunctionWithName:@"alphaTestIntersection"];
	if (!intersectionFunction) {
		return false;
	}
	
	albedoTextures = [_pipeline argumentPairWithFunction:intersectionFunction
											 bufferIndex:AlphaTestAlbedoTexturesIndex
												   label:@"SpecularPass.AlphaTest.albedoTextures"
											residencySet:_residencySet];

	pipelineState = [_pipeline computePipelineWithFunction:function
									  intersectionFunction:intersectionFunction
													 label:@"SpecularPass"];
	if (!pipelineState) {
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

	intersectionFunctionTable = [_pipeline intersectionFunctionTableForPipelineState:pipelineState
																intersectionFunction:intersectionFunction
																			   label:@"SpecularPass.intersectionFunctionTable"];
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
		id<MTLTexture> emissionMap = _textureManager.emissionMaps[textureID];

		[albedoTextures.argumentEncoder setTexture:albedoTexture atIndex:i];
		[emissionMaps.argumentEncoder setTexture:emissionMap atIndex:i];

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
	[intersectionFunctionTable setBuffer:albedoTextures.argumentBuffer offset:0 atIndex:AlphaTestAlbedoTexturesIndex];
	[argumentTable setResource:intersectionFunctionTable.gpuResourceID atBufferIndex:SpecularKernelIntersectionFunctionTableIndex];

	[argumentTable setAddress:_uniformsBuffer.gpuAddress atIndex:SpecularKernelUniformsIndex];
	[argumentTable setAddress:_geometryManager.perInstanceDataBuffer.gpuAddress atIndex:SpecularKernelPerInstanceDataIndex];
	[argumentTable setAddress:emissionMaps.argumentBuffer.gpuAddress atIndex:SpecularKernelEmissionMapsIndex];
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
