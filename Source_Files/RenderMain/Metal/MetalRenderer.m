//
//  MetalRenderer.m
//  libalephone
//
//  Created by Aanand Prasad on 28/08/2026.
//

#import <Foundation/Foundation.h>

#include <SDL2/SDL.h>
#include <SDL2/SDL_syswm.h>

#include <Cocoa/Cocoa.h>
#include <MetalKit/MetalKit.h>
#include <MetalFX/MetalFX.h>
#include <dispatch/dispatch.h>

#include "MetalRenderer.h"
#include "Shaders/ShaderTypes.h"
#include "MetalPipeline.h"

#include "GeometryManager.h"
#include "TextureManager.h"
#include "InitialRender.h"
#include "DiffusePass.h"
#include "SpecularPass.h"
#include "PostProcessor.h"
#include "FinalRender.h"
#include "LoadingScreen.h"
#include "Terminal.h"

#include "MetalTypes.h"
#include "Utils.h"
#include "Common.h"

const bool FULL_PATH_TRACING = true;
const PostProcessingType POST_PROCESSING_TYPE = NoPostProcessing;

API_AVAILABLE(macos(26.0))
@implementation MetalRenderer
{
	// External dependencies

	SDL_Window *window;
	SDL_Renderer *renderer;
	CAMetalLayer *metalLayer;
	id<CAMetalDrawable> metalDrawable;
	
	SDL_Surface *hudSurface;
	SDL_Surface *termSurface;

	Sky sky;
	Camera camera;
	
	// Metal pipeline internals
	
	MetalPipeline *pipeline;

	GeometryManager *geometryManager;
	TextureManager *textureManager;

	InitialRender *initialRender;
	DiffusePass *diffusePass;
	SpecularPass *specularPass;
	PostProcessor *postProcessor;
	FinalRender *finalRender;
	LoadingScreen *loadingScreen;
	Terminal *terminal;
	
	id<MTLFence> dynamicASBuildFence;
	id<MTLFence> initialPassFence;
	id<MTLFence> diffusePassFence;
	id<MTLFence> specularPassFence;
	id<MTLFence> postProcessingPassFence;
	
	// Constants shared across all pipelines
	id<MTLBuffer> uniformsBuffer;

	// Light source intensities (shared by all ray-tracing passes)
	id<MTLBuffer> lightSourcesBuffer;
	NSUInteger lightSourceCount;
}

- (MetalRenderer *) initializeWithWindow:(SDL_Window *)sdlWindow width:(int)width height:(int)height {
	window = sdlWindow;
	renderer = SDL_CreateRenderer(window, -1, SDL_RENDERER_PRESENTVSYNC);
	
	_view = [[View alloc] init];
	_view.viewportSize = simd_make_uint2(width, height);
	_view.frameNumber = 0;
	
	metalLayer = (__bridge CAMetalLayer*)SDL_RenderGetMetalLayer(renderer);

	pipeline = [[MetalPipeline alloc] init];
	pipeline.device = metalLayer.device;
	pipeline.commandQueue = [pipeline.device newMTL4CommandQueue];
	pipeline.commandBuffer = [pipeline.device newCommandBuffer];
	pipeline.defaultLibrary = [pipeline.device newDefaultLibrary];
	pipeline.commandAllocator = [pipeline.device newCommandAllocator];
	pipeline.sharedEvent = [pipeline.device newSharedEvent];
	[pipeline.commandQueue addResidencySet:metalLayer.residencySet];

	uniformsBuffer = [pipeline.device newBufferWithLength:sizeof(Uniforms) options:MTLResourceStorageModeShared];
	uniformsBuffer.label = @"Uniforms";

	dynamicASBuildFence = [pipeline.device newFence];
	initialPassFence = [pipeline.device newFence];
	diffusePassFence = [pipeline.device newFence];
	specularPassFence = [pipeline.device newFence];
	postProcessingPassFence = [pipeline.device newFence];
	
	dynamicASBuildFence.label = @"Dynamic AS build fence";
	initialPassFence.label = @"Initial pass fence";
	diffusePassFence.label = @"Diffuse pass fence";
	specularPassFence.label = @"Specular pass fence";
	postProcessingPassFence.label = @"Post-processing pass fence";
	
	textureManager = [[TextureManager alloc] init];
	textureManager.pipeline = pipeline;
	
	geometryManager = [[GeometryManager alloc] initWithPipeline:pipeline];
	geometryManager.view = _view;
	geometryManager.textureManager = textureManager;

	if (![geometryManager compile]) {
		return nil;
	}

	initialRender = [[InitialRender alloc] initWithPipeline:pipeline];
	initialRender.view = _view;
	initialRender.postProcessingType = POST_PROCESSING_TYPE;
	initialRender.uniformsBuffer = uniformsBuffer;
	initialRender.geometryManager = geometryManager;
	initialRender.textureManager = textureManager;

	if (![initialRender compile]) {
		return nil;
	}

	diffusePass = [[DiffusePass alloc] init];
	diffusePass.pipeline = pipeline;
	diffusePass.view = _view;
	diffusePass.textureManager = textureManager;
	diffusePass.geometryManager = geometryManager;
	diffusePass.uniformsBuffer = uniformsBuffer;
	diffusePass.initialRender = initialRender;
	
	if (![diffusePass compile]) {
		return nil;
	}
	
	specularPass = [[SpecularPass alloc] init];
	specularPass.pipeline = pipeline;
	specularPass.view = _view;
	specularPass.textureManager = textureManager;
	specularPass.geometryManager = geometryManager;
	specularPass.uniformsBuffer = uniformsBuffer;
	specularPass.initialRender = initialRender;
	
	if (![specularPass compile]) {
		return nil;
	}

	postProcessor = [[PostProcessor alloc] init];
	postProcessor.pipeline = pipeline;
	postProcessor.view = _view;
	postProcessor.initialRender = initialRender;
	postProcessor.inputTexture = diffusePass.outputTexture;
	postProcessor.uniformsBuffer = uniformsBuffer;
	
	if (![postProcessor compile]) {
		return nil;
	}
	
	finalRender = [[FinalRender alloc] init];
	finalRender.pipeline = pipeline;
	finalRender.view = _view;
	finalRender.postProcessingType = POST_PROCESSING_TYPE;
	finalRender.diffuseAlbedoTexture = initialRender.diffuseAlbedoTexture;
	finalRender.specularPassOutputTexture = specularPass.outputTexture;
	finalRender.rayTracingOutputTexture = diffusePass.outputTexture;
	finalRender.postProcessingScratchTexture = postProcessor.scratchTexture;
	finalRender.postProcessingOutputTexture = postProcessor.outputTexture;
	finalRender.uniformsBuffer = uniformsBuffer;
	
	if (![finalRender compileForPixelFormat:metalLayer.pixelFormat]) {
		return nil;
	}
	
	terminal = [[Terminal alloc] initWithPipeline:pipeline];
	terminal.view = _view;
	terminal.uniformsBuffer = uniformsBuffer;
	if (![terminal compileForPixelFormat:metalLayer.pixelFormat]) {
		return nil;
	}
	
	loadingScreen = [[LoadingScreen alloc] initWithPipeline:pipeline];
	loadingScreen.view = _view;
	if (![loadingScreen compileForPixelFormat:metalLayer.pixelFormat]) {
		return nil;
	}
	
	return self;
}

- (void) dealloc {
	if (renderer) {
		SDL_DestroyRenderer(renderer);
	}
}

- (void) updateSky:(Sky)newSky {
	sky = newSky;
}

- (void)addStaticPolygon:(MetalPolygon *)polygon {
	[geometryManager addStaticPolygon:polygon];
}

- (void)addStaticWall:(MetalWall *)wall {
	[geometryManager addStaticWall:wall];
}

-(void)addDynamicPolygon:(MetalPolygon *)polygon withID:(int)ID enabled:(BOOL)isEnabled {
	[geometryManager addDynamicPolygon:polygon withID:ID enabled:isEnabled];
}

-(void)addDynamicWall:(MetalWall *)wall enabled:(BOOL)isEnabled {
	[geometryManager addDynamicWall:wall enabled:isEnabled];
}

- (void) updateSprite:(MetalSprite *)sprite {
	[geometryManager updateSprite:sprite];
}

-(void)updateLightSourceCount:(NSUInteger)count {
	lightSourceCount = count;

	lightSourcesBuffer = [pipeline.device newBufferWithLength:sizeof(LightSource) * lightSourceCount
													  options:MTLResourceStorageModeShared];
	lightSourcesBuffer.label = @"lightSourcesBuffer";
	
	[diffusePass setLightSourcesBuffer:lightSourcesBuffer];
	[specularPass setLightSourcesBuffer:lightSourcesBuffer];
}

- (void)updateLightSourceIntensities:(float *)intensities {
	LightSource *target = (LightSource*)lightSourcesBuffer.contents;
	
	for (NSUInteger i = 0; i < lightSourceCount; i++) {
		target[i].intensity = intensities[i];
	}
}

- (void) startUpdatingAllGeometry {
	[geometryManager startUpdatingAllGeometry];

	[textureManager startUpdatingAllGeometry];
	[textureManager addPlaceholderTextureWithID:PLACEHOLDER_TEXTURE_ID];
}

- (void) finishUpdatingAllGeometry {
	[geometryManager finishUpdatingAllGeometry];
	[textureManager finishUpdatingAllGeometry];

	// We're needlessly building dynamic geometry twice on level load, although the perf hit is negligible
	[pipeline begin];
	[geometryManager encodeBuildCommandsForAllGeometry];
	[pipeline end];
}

- (void) startUpdatingDynamicGeometry {
	[geometryManager startUpdatingDynamicGeometry];
	[textureManager startUpdatingDynamicGeometry];
}

- (void) finishUpdatingDynamicGeometry {
	[geometryManager finishUpdatingDynamicGeometry];
	[textureManager finishUpdatingDynamicGeometry];
}

-(NSUInteger)indexOfTextureWithID:(NSString *)textureID {
	return [textureManager indexOfTextureWithID:textureID];
}

-(NSUInteger)addTextureWithID:(NSString *)textureID albedo:(MetalImage *)albedo normal:(MetalImage *)normal emission:(MetalImage *)emission {
	return [textureManager addTextureWithID:textureID albedo:albedo normal:normal emission:emission];
}

-(NSUInteger)addPlaceholderTextureWithID:(NSString *)textureID {
	return [textureManager addPlaceholderTextureWithID:textureID];
}

- (void)renderLoadingScreenWithProgress:(float)progress {
	[loadingScreen renderToDrawable:[metalLayer nextDrawable] progress:progress];
}

- (void) begin {
	_view.frameNumber += 1;

	if (POST_PROCESSING_TYPE == TemporalUpscale || POST_PROCESSING_TYPE == TemporalDenoisedUpscale) {
		_view.jitter = simd_make_float2(drand48(), drand48()) - 0.5;
	} else {
		_view.jitter = simd_make_float2(0.0, 0.0);
	}
}

- (void) end {
	// Rotate sun and ensure position is a unit vector
	Sky adjustedSky = sky;
	simd_quatf sunRotation = simd_quaternion(fmod(_view.frameNumber * sky.sunRotationSpeed, 2*M_PI), sky.sunRotationAxis);
	adjustedSky.sunPosition = simd_normalize(simd_mul(simd_matrix4x4(sunRotation), simd_make_float4(sky.sunPosition, 1.0)).xyz);

	Camera previousCamera = camera;
	camera = _view.camera;
	
	Uniforms uniforms;
	uniforms.fullPathTracing = FULL_PATH_TRACING;
	uniforms.resolution = _view.viewportSize;
	uniforms.frameNumber = _view.frameNumber;
	uniforms.camera = camera;
	uniforms.previousCamera = (_view.frameNumber > 1) ? previousCamera : camera;
	uniforms.sky = adjustedSky;
	uniforms.weaponFlare = _view.weaponFlare;
	uniforms.flashlight = _view.flashlight;
	uniforms.isInMedium = _view.isInMedium;
	memcpy(uniformsBuffer.contents, &uniforms, sizeof(Uniforms));
		
	metalDrawable = [metalLayer nextDrawable];

	[pipeline begin];
	
	NSMutableArray<id<MTLFence>> *setupFences = [NSMutableArray array];
	
	geometryManager.fencesToUpdate = @[dynamicASBuildFence];
	[setupFences addObject:dynamicASBuildFence];
	[geometryManager encodeBuildCommandsForDynamicGeometry];

	initialRender.fencesToUpdate = @[initialPassFence];
	[setupFences addObject:initialPassFence];
	[initialRender encode];

	diffusePass.fencesToAwait = setupFences;
	diffusePass.fencesToUpdate = @[diffusePassFence];
	[diffusePass encode];
	
	specularPass.fencesToAwait = setupFences;
	specularPass.fencesToUpdate = @[specularPassFence];
	[specularPass encode];

	if (POST_PROCESSING_TYPE == TemporalUpscale || POST_PROCESSING_TYPE == TemporalDenoisedUpscale) {
		[pipeline end];
		
		if (POST_PROCESSING_TYPE == TemporalUpscale) {
			[postProcessor encodeTemporalUpscaleUpdatingFence:postProcessingPassFence];
		} else if (POST_PROCESSING_TYPE == TemporalDenoisedUpscale) {
			[postProcessor encodeTemporalDenoisedUpscaleUpdatingFence:postProcessingPassFence];
		}
		
		[pipeline begin];

		finalRender.fencesToAwait = @[];
	} else {
		finalRender.fencesToAwait = @[diffusePassFence, specularPassFence];
	}

	[finalRender encodeToOutputTexture:metalDrawable.texture];

	[pipeline end];

	[pipeline.commandQueue waitForDrawable:metalDrawable];
	[pipeline.commandQueue signalDrawable:metalDrawable];
}

-(void)blitHUDFromSurface:(SDL_Surface *)surface {
	if (hudSurface != surface) {
		hudSurface = surface;
		[finalRender setHUDTexture:[self textureFromSurface:surface]];
	}

	[finalRender.HUDTexture replaceRegion:MTLRegionMake2D(0, 0, hudSurface->w, hudSurface->h)
							  mipmapLevel:0
								withBytes:hudSurface->pixels
							  bytesPerRow:hudSurface->pitch];
}

-(void)renderTerminalFromSurface:(SDL_Surface *)surface {
	if (termSurface != surface) {
		termSurface = surface;
		[terminal setTexture:[self textureFromSurface:surface]];
	}

	[terminal.texture replaceRegion:MTLRegionMake2D(0, 0, termSurface->w, termSurface->h)
						mipmapLevel:0
						  withBytes:termSurface->pixels
						bytesPerRow:termSurface->pitch];
	
	metalDrawable = [metalLayer nextDrawable];
	[terminal renderToDrawable:metalDrawable];
}

-(id<MTLTexture>)textureFromSurface:(SDL_Surface*)surface {
	MTLTextureDescriptor *desc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
																					width:surface->w
																				   height:surface->h
																				mipmapped:NO];

	return [pipeline.device newTextureWithDescriptor:desc];
}

- (void)presentFrame {
	if (metalDrawable) {
		[metalDrawable present];
		metalDrawable = nil;
	}
}

@end
