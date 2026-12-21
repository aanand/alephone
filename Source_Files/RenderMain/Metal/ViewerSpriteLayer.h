//
//  ViewerSpriteLayer.h
//  AlephOne
//
//  Created by Aanand Prasad on 20/12/2026.
//

#import <Foundation/Foundation.h>
#import <Metal/Metal.h>

#import "MetalTypes.h"
#import "MetalPipeline.h"
#import "View.h"
#import "TextureManager.h"

NS_ASSUME_NONNULL_BEGIN

@interface ViewerSpriteLayer : NSObject

@property (nonatomic) View *view;
@property (nonatomic) TextureManager *textureManager;
@property (nonatomic) id<MTLBuffer> uniformsBuffer;

@property (nonatomic) NSArray<id<MTLFence>>* fencesToAwait;
@property (nonatomic) NSArray<id<MTLFence>>* fencesToUpdate;

@property (nonatomic, readonly) id<MTLTexture> outputTexture;

- (instancetype) initWithPipeline:(MetalPipeline *)pipeline;

- (bool) compileForPixelFormat:(MTLPixelFormat)pixelFormat;

- (void) clearSprites;
- (void) addSprite:(MetalViewerSprite*)sprite;

- (void) encode;

@end

NS_ASSUME_NONNULL_END
