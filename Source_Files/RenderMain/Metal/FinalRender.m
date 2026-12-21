//
//  FinalRender.m
//  AlephOne
//
//  Created by Aanand Prasad on 01/11/2026.
//

#import "FinalRender.h"

@implementation FinalRender
{
	id<MTLRenderPipelineState> pipelineState;
	id<MTL4ArgumentTable> fragmentArgumentTable;
	id<MTLTexture> hudTexture;

	NSArray<id<MTLTexture>> *worldTextures;
	uint8 worldTextureIndex;
}

-(void)dealloc {
	if (_pipeline && _residencySet) {
		[_pipeline.commandQueue removeResidencySet:_residencySet];
	}
}

-(bool)compileForPixelFormat:(MTLPixelFormat)pixelFormat {
	pipelineState = [_pipeline renderPipelineStateWithVertexFunction:@"screenFillingQuadShader"
													fragmentFunction:@"finalRenderFragmentShader"
															   label:@"Final render"
														 pixelFormat:pixelFormat];
	if (!pipelineState) {
		return false;
	}

	NSError *error;
	
	MTL4ArgumentTableDescriptor *fragmentArgumentTableDescriptor = [MTL4ArgumentTableDescriptor new];
	fragmentArgumentTableDescriptor.maxTextureBindCount = FinalRenderFragmentShader_NumTextures;
	fragmentArgumentTableDescriptor.maxBufferBindCount = FinalRenderFragmentShader_NumBuffers;
	fragmentArgumentTableDescriptor.label = @"[FinalRender] Fragment argument table";
	fragmentArgumentTable = [_pipeline.device newArgumentTableWithDescriptor:fragmentArgumentTableDescriptor error:&error];
	if (error) {
		NSLog(@"%@", error);
		return false;
	}
	
	MTLResidencySetDescriptor *residencySetDescriptor = [MTLResidencySetDescriptor new];
	residencySetDescriptor.label = @"[FinalRender] residencySet";
	_residencySet = [_pipeline.device newResidencySetWithDescriptor:residencySetDescriptor error:&error];
	if (error) {
		NSLog(@"%@", error);
		return false;
	}
	[_pipeline.commandQueue addResidencySet:_residencySet];
	
	NSAssert(_uniformsBuffer != nil, @"uniformsBuffer is not set");
	[_residencySet addAllocation:_uniformsBuffer];
	
	NSAssert(_viewerSpriteLayer != nil, @"viewerSpriteLayer is not set");
	[_residencySet addAllocation:_viewerSpriteLayer.outputTexture];

	NSArray<id<MTLTexture>> *baseTextures = @[
		_diffusePass.outputTexture,
		_initialRender.diffuseAlbedoTexture,
		_initialRender.specularAlbedoTexture,
		_initialRender.depthTexture,
		_initialRender.normalTexture,
		_initialRender.motionTexture,
	];
	
	if (_postProcessingType == NoPostProcessing) {
		worldTextures = baseTextures;
	} else {
		worldTextures = [@[_postProcessor.outputTexture] arrayByAddingObjectsFromArray:baseTextures];
	}
	
	worldTextureIndex = 0;

	for (id<MTLTexture> texture in worldTextures) {
		[_residencySet addAllocation:texture];
	}

	[_residencySet commit];
	
	return true;
}

-(void)cycleDebugView {
	worldTextureIndex = (worldTextureIndex + 1) % worldTextures.count;
}

-(id<MTLTexture>)HUDTexture {
	return hudTexture;
}

-(void)setHUDTexture:(id<MTLTexture>)texture {
	if (hudTexture) [_residencySet removeAllocation:hudTexture];
	hudTexture = texture;
	[_residencySet addAllocation:hudTexture];
	[_residencySet commit];
}

-(void) encodeToOutputTexture:(id<MTLTexture>)outputTexture
{
	MTL4RenderPassDescriptor *configuration = [MTL4RenderPassDescriptor new];
	configuration.colorAttachments[0].texture = outputTexture;
	configuration.colorAttachments[0].loadAction = MTLLoadActionClear;
	configuration.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 1.0);
	configuration.colorAttachments[0].storeAction = MTLStoreActionStore;

	id<MTL4RenderCommandEncoder> encoder = [_pipeline.commandBuffer renderCommandEncoderWithDescriptor:configuration];
	if (!encoder) {
		NSLog(@"Failed to create render command encoder");
		return;
	}
	encoder.label = [NSString stringWithFormat:@"Final render (frame %llu)", _view.frameNumber];
	
	for (id<MTLFence> fence in _fencesToAwait) [encoder waitForFence:fence beforeEncoderStages:MTLStageVertex];

	[encoder setRenderPipelineState:pipelineState];
	[encoder setViewport:[_view getViewportWithPixelScaling:YES]];

	[fragmentArgumentTable setAddress:_uniformsBuffer.gpuAddress atIndex:FinalRenderFragmentShaderUniformsIndex];
	[fragmentArgumentTable setTexture:worldTextures[worldTextureIndex].gpuResourceID atIndex:FinalRenderFragmentShaderWorldTextureIndex];
	[fragmentArgumentTable setTexture:_viewerSpriteLayer.outputTexture.gpuResourceID atIndex:FinalRenderFragmentShaderViewerSpriteLayerTextureIndex];
	[fragmentArgumentTable setTexture:hudTexture.gpuResourceID atIndex:FinalRenderFragmentShaderHUDTextureIndex];
	[encoder setArgumentTable:fragmentArgumentTable atStages:MTLRenderStageFragment];
	[encoder drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:6];
	
	for (id<MTLFence> fence in _fencesToUpdate) [encoder updateFence:fence afterEncoderStages:MTLStageFragment];

	[encoder endEncoding];
}


@end
