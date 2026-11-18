//
//  InitialRender.m
//  AlephOne
//
//  Created by Aanand Prasad on 31/10/2026.
//

#import "InitialRender.h"

#import <Metal/Metal.h>
#import "MetalTypes.h"

const NSString *kernelFunctionName = @"initialRays";

@implementation InitialRender
{
	MetalPipeline *_pipeline;
	View *_view;
	PostProcessingType _postProcessingType;

	id<MTLComputePipelineState> pipelineState;
	id<MTL4ArgumentTable> argumentTable;
	id<MTLIntersectionFunctionTable> intersectionFunctionTable;

	MetalArgumentPair *albedoTextures;
	MetalArgumentPair *albedoTexturesForIntersectionFunction;
	MetalArgumentPair *normalMaps;
}

-(instancetype)initWithPipeline:(MetalPipeline *)pipeline {
	_pipeline = pipeline;

	if (self = [super init]) {
		if (![self setupResidencySet]) {
			return nil;
		}
	}

	return self;
}

-(void)dealloc {
	if (_pipeline && _residencySet) {
		[_pipeline.commandQueue removeResidencySet:_residencySet];
	}
}

-(bool)compile {
	if (![self setupTextures]) {
		return false;
	}

	if (![self compilePipelineState]) {
		return false;
	}
	
	NSAssert(_uniformsBuffer != nil, @"uniformsBuffer is not set");
	[_residencySet addAllocation:_uniformsBuffer];
	[_residencySet addAllocation:_geometryManager.perInstanceDataBuffer];
	[_residencySet commit];
	
	return true;
}

-(bool)setupResidencySet {
	NSError *error;

	MTLResidencySetDescriptor *residencySetDescriptor = [MTLResidencySetDescriptor new];
	residencySetDescriptor.label = @"[InitialRender] residencySet";
	_residencySet = [_pipeline.device newResidencySetWithDescriptor:residencySetDescriptor
															  error:&error];
	if (error) {
		NSLog(@"%@", error);
		return false;
	}
	
	[_pipeline.commandQueue addResidencySet:_residencySet];

	return true;
}

-(bool)setupTextures {
	MTLTextureDescriptor *initial = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:DiffuseAlbedoPixelFormat
																					   width:_view.viewportSize.x
																					  height:_view.viewportSize.y
																				   mipmapped:NO];
	initial.storageMode = MTLStorageModePrivate;
	initial.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite;
	_diffuseAlbedoTexture = [_pipeline.device newTextureWithDescriptor:initial];
	_diffuseAlbedoTexture.label = @"Diffuse Albedo";
	[_residencySet addAllocation:_diffuseAlbedoTexture];
	
	initial.pixelFormat = SpecularAlbedoPixelFormat;
	_specularAlbedoTexture = [_pipeline.device newTextureWithDescriptor:initial];
	_specularAlbedoTexture.label = @"Specular Albedo";
	[_residencySet addAllocation:_specularAlbedoTexture];
	
	initial.pixelFormat = RoughnessPixelFormat;
	_roughnessTexture = [_pipeline.device newTextureWithDescriptor:initial];
	_roughnessTexture.label = @"Roughness";
	[_residencySet addAllocation:_roughnessTexture];
	
	initial.pixelFormat = DepthPixelFormat;
	_depthTexture = [_pipeline.device newTextureWithDescriptor:initial];
	_depthTexture.label = @"Depth";
	[_residencySet addAllocation:_depthTexture];
	
	initial.pixelFormat = NormalPixelFormat;
	_normalTexture = [_pipeline.device newTextureWithDescriptor:initial];
	_normalTexture.label = @"Normal";
	[_residencySet addAllocation:_normalTexture];
	
	initial.pixelFormat = MotionPixelFormat;
	_motionTexture = [_pipeline.device newTextureWithDescriptor:initial];
	_motionTexture.label = @"Motion";
	[_residencySet addAllocation:_motionTexture];
	
	NSMutableSet<id<MTLTexture>> *tmpTextures = [NSMutableSet setWithArray:@[
		_diffuseAlbedoTexture,
		_normalTexture,
		_depthTexture,
		_motionTexture,
	]];
	
	if (_postProcessingType == TemporalDenoisedUpscale) {
		[tmpTextures addObjectsFromArray:@[
			_specularAlbedoTexture,
			_roughnessTexture,
		]];
	}
	
	_textures = [NSSet setWithSet:tmpTextures];
	
	return true;
}

-(bool) compilePipelineState {
	NSError *error;

	id<MTLFunction> function = [_pipeline.defaultLibrary newFunctionWithName:[kernelFunctionName copy]];
	
	albedoTextures = [_pipeline argumentPairWithFunction:function
											 bufferIndex:InitialKernelAlbedoTexturesIndex
												   label:@"InitialRender.albedoTextures"
											residencySet:_residencySet];
	normalMaps = [_pipeline argumentPairWithFunction:function
										 bufferIndex:InitialKernelNormalMapsIndex
											   label:@"InitialRender.normalMaps"
										residencySet:_residencySet];
	
	id<MTLFunction> intersectionFunction = [_pipeline intersectionFunctionWithName:@"alphaTestIntersection"];
	if (!intersectionFunction) {
		return false;
	}
	
	albedoTexturesForIntersectionFunction = [_pipeline argumentPairWithFunction:intersectionFunction
																	bufferIndex:AlphaTestAlbedoTexturesIndex
																		  label:@"InitialRender.AlphaTest.albedoTextures"
																   residencySet:_residencySet];
	
	pipelineState = [_pipeline computePipelineWithFunction:function
									  intersectionFunction:intersectionFunction
													 label:@"InitialRender"];
	if (!pipelineState) {
		return false;
	}

	MTL4ArgumentTableDescriptor *atDesc = [MTL4ArgumentTableDescriptor new];
	atDesc.maxBufferBindCount = InitialKernelVertexShader_NumBuffers;
	atDesc.maxTextureBindCount = InitialKernel_NumTextures;
	atDesc.label = @"[InitialRender] argument table";
	argumentTable = [_pipeline.device newArgumentTableWithDescriptor:atDesc error:&error];
	if (!argumentTable) {
		NSLog(@"%@", error);
		return false;
	}

	intersectionFunctionTable = [_pipeline intersectionFunctionTableForPipelineState:pipelineState
																intersectionFunction:intersectionFunction
																			   label:@"InitialRender.intersectionFunctionTable"];
	[_residencySet addAllocation:intersectionFunctionTable];

	return true;
}

- (void) encode
{
	for (NSUInteger i = 0; i < _textureManager.textureIDs.count; i++) {
		id<MTLTexture> albedoTexture = _textureManager.albedoTextures[_textureManager.textureIDs[i]];
		[albedoTextures.argumentEncoder setTexture:albedoTexture atIndex:i];
		[albedoTexturesForIntersectionFunction.argumentEncoder setTexture:albedoTexture atIndex:i];
		
		id<MTLTexture> normalTexture = _textureManager.normalMaps[_textureManager.textureIDs[i]];
		[normalMaps.argumentEncoder setTexture:normalTexture atIndex:i];

		[_residencySet addAllocation:albedoTexture];
		[_residencySet addAllocation:normalTexture];
	}
	[_residencySet commit];

	NSString *label = [NSString stringWithFormat:@"Initial render (frame %llu)", _view.frameNumber];
	id<MTL4ComputeCommandEncoder> encoder = [_pipeline createComputeCommandEncoderForPipeline:pipelineState
																						label:label];

	for (id<MTLFence> fence in _fencesToAwait) [encoder waitForFence:fence beforeEncoderStages:MTLStageDispatch];

	[argumentTable setResource:_geometryManager.topLevelIAS.gpuResourceID atBufferIndex:InitialKernelAccelerationStructureIndex];

	[intersectionFunctionTable setBuffer:_geometryManager.perInstanceDataBuffer offset:0 atIndex:AlphaTestPerInstanceDataIndex];
	[intersectionFunctionTable setBuffer:albedoTexturesForIntersectionFunction.argumentBuffer offset:0 atIndex:AlphaTestAlbedoTexturesIndex];
	[argumentTable setResource:intersectionFunctionTable.gpuResourceID atBufferIndex:InitialKernelIntersectionFunctionTableIndex];

	[argumentTable setAddress:_uniformsBuffer.gpuAddress atIndex:InitialKernelUniformsIndex];
	[argumentTable setAddress:_geometryManager.perInstanceDataBuffer.gpuAddress atIndex:InitialKernelPerInstanceDataIndex];

	[argumentTable setAddress:albedoTextures.argumentBuffer.gpuAddress atIndex:InitialKernelAlbedoTexturesIndex];
	[argumentTable setAddress:normalMaps.argumentBuffer.gpuAddress atIndex:InitialKernelNormalMapsIndex];

	[argumentTable setTexture:_diffuseAlbedoTexture.gpuResourceID atIndex:InitialKernelOutputDiffuseAlbedo];
	[argumentTable setTexture:_specularAlbedoTexture.gpuResourceID atIndex:InitialKernelOutputSpecularAlbedo];
	[argumentTable setTexture:_roughnessTexture.gpuResourceID atIndex:InitialKernelOutputRoughness];
	[argumentTable setTexture:_depthTexture.gpuResourceID atIndex:InitialKernelOutputDepth];
	[argumentTable setTexture:_normalTexture.gpuResourceID atIndex:InitialKernelOutputNormal];
	[argumentTable setTexture:_motionTexture.gpuResourceID atIndex:InitialKernelOutputMotion];
	
	[encoder setArgumentTable:argumentTable];

	MTLSize threadsPerGrid = MTLSizeMake(_view.viewportSize.x, _view.viewportSize.y, 1);
	[encoder dispatchThreads:threadsPerGrid threadsPerThreadgroup:[_pipeline getThreadsPerThreadgroupForPipeline:pipelineState]];

	for (id<MTLFence> fence in _fencesToUpdate) [encoder updateFence:fence afterEncoderStages:MTLStageDispatch];

	[encoder endEncoding];
}

@end
