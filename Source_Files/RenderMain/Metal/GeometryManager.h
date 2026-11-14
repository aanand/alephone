//
//  GeometryManager.h
//  AlephOne
//
//  Created by Aanand Prasad on 31/10/2026.
//

#import <Foundation/Foundation.h>

#import "MetalTypes.h"
#import "MetalPipeline.h"
#import "TextureManager.h"
#import "View.h"

NS_ASSUME_NONNULL_BEGIN

@interface GeometryManager : NSObject

@property (nonatomic) View *view;
@property (nonatomic) TextureManager *textureManager;
@property (nonatomic) NSArray<id<MTLFence>> *fencesToUpdate;

// Triangle data for rasterizer
@property (nonatomic, readonly) id<MTLBuffer> rasterizerVertexBuffer;
- (NSUInteger) numRasterizerTriangles;

// Acceleration structure for raytracer
@property (nonatomic, readonly) id<MTLBuffer> perInstanceDataBuffer;
@property (nonatomic, readonly) id<MTLAccelerationStructure> topLevelIAS;

- (instancetype) initWithPipeline:(MetalPipeline*)pipeline;
- (bool) compile;

- (void) startUpdatingAllGeometry;
- (void) finishUpdatingAllGeometry;
- (void) startUpdatingDynamicGeometry;
- (void) finishUpdatingDynamicGeometry;

- (void) encodeBuildCommandsForAllGeometry;
- (void) encodeBuildCommandsForDynamicGeometry;

- (void) addStaticPolygon:(MetalPolygon*)polygon;
- (void) addDynamicPolygon:(MetalPolygon*)polygon withID:(int)ID enabled:(BOOL)isEnabled;
- (void) addStaticWall:(MetalWall*)wall;
- (void) addDynamicWall:(MetalWall*)wall enabled:(BOOL)isEnabled;
- (void) updateSprite:(MetalSprite*)sprite;

@end

NS_ASSUME_NONNULL_END
