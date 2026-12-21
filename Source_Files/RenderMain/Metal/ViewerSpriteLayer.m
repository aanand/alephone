//
//  ViewerSpriteLayer.m
//  AlephOne
//
//  Created by Aanand Prasad on 20/12/2026.
//

#import "ViewerSpriteLayer.h"

#define MAX_SPRITES 10

@implementation ViewerSpriteLayer
{
	MetalPipeline *_pipeline;
	id<MTLRenderPipelineState> _pipelineState;
	id<MTL4ArgumentTable> _vertexArgumentTable;
	id<MTL4ArgumentTable> _fragmentArgumentTable;
	MetalArgumentPair *_textures;
	id<MTLBuffer> _vertexBuffer;
	id<MTLResidencySet> _residencySet;

	uint8 _numSprites;
}

- (instancetype) initWithPipeline:(MetalPipeline *)pipeline {
	if (self = [super init]) {
		_pipeline = pipeline;
	}
	return self;
}

-(void)dealloc {
	if (_pipeline && _residencySet) {
		[_pipeline.commandQueue removeResidencySet:_residencySet];
	}
}

-(bool)compileForPixelFormat:(MTLPixelFormat)pixelFormat {
	_pipelineState = [_pipeline renderPipelineStateWithVertexFunction:@"viewerSpriteLayerVertexShader"
													 fragmentFunction:@"viewerSpriteLayerFragmentShader"
																label:@"Viewer sprite layer"
														  pixelFormat:pixelFormat];
	if (!_pipelineState) {
		return false;
	}

	NSError *error;

	MTL4ArgumentTableDescriptor *vertexATDesc = [MTL4ArgumentTableDescriptor new];
	vertexATDesc.maxBufferBindCount = ViewerSpriteLayerVertexShader_NumBuffers;
	vertexATDesc.label = @"ViewerSpriteLayer.vertexArgumentTable";
	_vertexArgumentTable = [_pipeline.device newArgumentTableWithDescriptor:vertexATDesc error:&error];
	if (!_vertexArgumentTable) {
		NSLog(@"%@", error);
		return false;
	}
	
	MTL4ArgumentTableDescriptor *fragmentATDesc = [MTL4ArgumentTableDescriptor new];
	fragmentATDesc.maxBufferBindCount = ViewerSpriteLayerFragmentShader_NumBuffers;
	fragmentATDesc.label = @"ViewerSpriteLayer.fragmentArgumentTable";
	_fragmentArgumentTable = [_pipeline.device newArgumentTableWithDescriptor:fragmentATDesc error:&error];
	if (!_fragmentArgumentTable) {
		NSLog(@"%@", error);
		return false;
	}
	
	MTLResidencySetDescriptor *rsDesc = [MTLResidencySetDescriptor new];
	rsDesc.label = @"ViewerSpriteLayer.residencySet";
	_residencySet = [_pipeline.device newResidencySetWithDescriptor:rsDesc error:&error];
	if (!_residencySet) {
		NSLog(@"%@", error);
		return false;
	}
	[_pipeline.commandQueue addResidencySet:_residencySet];
	
	NSAssert(_uniformsBuffer != nil, @"uniformsBuffer is not set");
	[_residencySet addAllocation:_uniformsBuffer];
	
	id<MTLFunction> fragmentFunction = [_pipeline.defaultLibrary newFunctionWithName:@"viewerSpriteLayerFragmentShader"];
	
	_textures = [_pipeline argumentPairWithFunction:fragmentFunction
										bufferIndex:ViewerSpriteLayerFragmentShaderTexturesIndex
											  label:@"ViewerSpriteLayer.textures"
									   residencySet:_residencySet];
	
	_vertexBuffer = [_pipeline.device newBufferWithLength:(MAX_SPRITES * sizeof(ViewVertex) * 6)
												  options:MTLResourceStorageModeShared];
	[_residencySet addAllocation:_vertexBuffer];
	
	MTLTextureDescriptor *texDesc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:pixelFormat
																					   width:_view.viewportSize.x
																					  height:_view.viewportSize.y
																				   mipmapped:NO];
	texDesc.storageMode = MTLStorageModePrivate;
	texDesc.usage = MTLTextureUsageShaderRead | MTLTextureUsageRenderTarget;
	_outputTexture = [_pipeline.device newTextureWithDescriptor:texDesc];
	[_residencySet addAllocation:_outputTexture];

	[_residencySet commit];
	
	return true;
}

-(void)clearSprites {
	_numSprites = 0;
}

-(void)addSprite:(MetalViewerSprite)sprite {
	NSAssert(_numSprites < MAX_SPRITES, @"ViewerSpriteLayer: exceeded MAX_SPRITES");

	ViewVertex bottomLeft = {
		.position = sprite.vertices[0],
		.uv = sprite.uv[0],
		.textureIndex = sprite.textureIndex,
		.isSubstituteTexture = sprite.isSubstituteTexture,
	};
	ViewVertex topLeft = {
		.position = sprite.vertices[1],
		.uv = sprite.uv[1],
		.textureIndex = sprite.textureIndex,
		.isSubstituteTexture = sprite.isSubstituteTexture,
	};
	ViewVertex topRight = {
		.position = sprite.vertices[2],
		.uv = sprite.uv[2],
		.textureIndex = sprite.textureIndex,
		.isSubstituteTexture = sprite.isSubstituteTexture,
	};
	ViewVertex bottomRight = {
		.position = sprite.vertices[3],
		.uv = sprite.uv[3],
		.textureIndex = sprite.textureIndex,
		.isSubstituteTexture = sprite.isSubstituteTexture,
	};

	ViewVertex *vertices = (ViewVertex*)_vertexBuffer.contents + (_numSprites * 6);
	vertices[0] = bottomLeft;
	vertices[1] = topLeft;
	vertices[2] = topRight;
	vertices[3] = bottomLeft;
	vertices[4] = topRight;
	vertices[5] = bottomRight;
	
	_numSprites++;
}

-(void)encode {
	for (NSUInteger i = 0; i < _textureManager.textureIDs.count; i++) {
		id<MTLTexture> albedoTexture = _textureManager.albedoTextures[_textureManager.textureIDs[i]];
		[_textures.argumentEncoder setTexture:albedoTexture atIndex:i];
		
		[_residencySet addAllocation:albedoTexture];
	}
	[_residencySet commit];

	MTL4RenderPassDescriptor *configuration = [MTL4RenderPassDescriptor new];
	configuration.colorAttachments[0].texture = _outputTexture;
	configuration.colorAttachments[0].loadAction = MTLLoadActionClear;
	configuration.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0);
	configuration.colorAttachments[0].storeAction = MTLStoreActionStore;
	
	id<MTL4RenderCommandEncoder> encoder = [_pipeline.commandBuffer renderCommandEncoderWithDescriptor:configuration];
	if (!encoder) {
		NSLog(@"Failed to create render command encoder");
		return;
	}
	encoder.label = [NSString stringWithFormat:@"Viewer sprite layer (frame %llu)", _view.frameNumber];
	
	for (id<MTLFence> fence in _fencesToAwait) [encoder waitForFence:fence beforeEncoderStages:MTLStageVertex];

	[encoder setRenderPipelineState:_pipelineState];
	[encoder setViewport:[_view getViewportWithPixelScaling:NO]];
	
	[_vertexArgumentTable setAddress:_uniformsBuffer.gpuAddress atIndex:ViewerSpriteLayerVertexShaderUniformsIndex];
	[_vertexArgumentTable setAddress:_vertexBuffer.gpuAddress atIndex:ViewerSpriteLayerVertexShaderVerticesIndex];
	[encoder setArgumentTable:_vertexArgumentTable atStages:MTLRenderStageVertex];
	
	[_fragmentArgumentTable setAddress:_textures.argumentBuffer.gpuAddress atIndex:ViewerSpriteLayerFragmentShaderTexturesIndex];
	[encoder setArgumentTable:_fragmentArgumentTable atStages:MTLRenderStageFragment];
	
	[encoder drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:(_numSprites * 6)];
	
	for (id<MTLFence> fence in _fencesToUpdate) [encoder updateFence:fence afterEncoderStages:MTLStageFragment];

	[encoder endEncoding];
}

@end
