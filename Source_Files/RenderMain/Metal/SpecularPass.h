//
//  SpecularPass.h
//  AlephOne
//
//  Created by Aanand Prasad on 11/11/2026.
//

#import <Foundation/Foundation.h>

#import <Metal/Metal.h>

#import "MetalPipeline.h"
#import "GeometryManager.h"
#import "TextureManager.h"
#import "InitialRender.h"
#import "View.h"

NS_ASSUME_NONNULL_BEGIN

@interface SpecularPass : NSObject

// Dependencies

@property (nonatomic) MetalPipeline *pipeline;
@property (nonatomic) View *view;
@property (nonatomic) GeometryManager *geometryManager;
@property (nonatomic) TextureManager *textureManager;
@property (nonatomic) InitialRender *initialRender;

// Inputs

@property (nonatomic) id<MTLBuffer> uniformsBuffer;

// Control flow

@property (nonatomic) NSArray<id<MTLFence>>* fencesToAwait;
@property (nonatomic) NSArray<id<MTLFence>>* fencesToUpdate;

// Owned resources

@property (nonatomic, readonly) id<MTLTexture> outputTexture;
@property (nonatomic, readonly) id<MTLResidencySet> residencySet;

// Lifecycle

- (bool) compile;

- (void) setLightSourcesBuffer:(id<MTLBuffer>)newBuffer;

- (void) encode;

@end

NS_ASSUME_NONNULL_END
