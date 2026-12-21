//
//  FinalRender.h
//  AlephOne
//
//  Created by Aanand Prasad on 01/11/2026.
//

#import <Foundation/Foundation.h>
#import <Metal/Metal.h>

#import "MetalPipeline.h"
#import "View.h"
#import "InitialRender.h"
#import "DiffusePass.h"
#import "PostProcessor.h"
#import "ViewerSpriteLayer.h"
#import "Common.h"

NS_ASSUME_NONNULL_BEGIN

@interface FinalRender : NSObject

// Dependencies

@property (nonatomic) MetalPipeline *pipeline;
@property (nonatomic) View *view;
@property (nonatomic) InitialRender *initialRender;
@property (nonatomic) DiffusePass *diffusePass;
@property (nonatomic) PostProcessor *postProcessor;
@property (nonatomic) ViewerSpriteLayer *viewerSpriteLayer;
@property (nonatomic, assign) PostProcessingType postProcessingType;

// Inputs

@property (nonatomic) id<MTLBuffer> uniformsBuffer;

@property (nonatomic) NSArray<id<MTLFence>>* fencesToAwait;
@property (nonatomic) NSArray<id<MTLFence>>* fencesToUpdate;

// Outputs

@property (nonatomic, readonly) id<MTLResidencySet> residencySet;

// Lifecycle

- (bool) compileForPixelFormat:(MTLPixelFormat)pixelFormat;
- (id<MTLTexture>)HUDTexture;
- (void) setHUDTexture:(id<MTLTexture>)hudTexture;
- (void) encodeToOutputTexture:(id<MTLTexture>)outputTexture;
- (void) cycleDebugView;

@end

NS_ASSUME_NONNULL_END
