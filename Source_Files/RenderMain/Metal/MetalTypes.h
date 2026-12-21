//
//  MetalTypes.h
//  AlephOne
//
//  Created by Aanand Prasad on 12/09/2026.
//

#ifndef MetalTypes_h
#define MetalTypes_h

#import <Foundation/NSObject.h>
#import <simd/simd.h>

#import "Shaders/ShaderTypes.h"

#pragma mark - Texture-related types

@interface MetalImage : NSObject

@property (nonatomic, readonly) NSUInteger width;
@property (nonatomic, readonly) NSUInteger height;
@property (nonatomic, readonly) NSData* data;

- (MetalImage*) initWithWidth:(NSUInteger)width height:(NSUInteger)height pixels:(const uint32*)pixels;

@end

#pragma mark - Geometry utilities

/**
 A triangle, used by the rasterizer pipeline and when building batches of static geometry.
 */
typedef struct {
	WorldVertex v0;
	WorldVertex v1;
	WorldVertex v2;
	Surface surface;
} Triangle;

#pragma mark - Raytracing primitives

/**
 A protocol for exporting data from some game object to a Primitive Acceleration Structure
 */
@protocol ASTrianglePrimitive <NSObject>

- (NSUInteger) numTriangles;
- (simd_float3*) vertices;
- (void*) primitiveData;

@end

/**
 A raytracing primitive that's just an arbitrary batch of wall/floor/ceiling triangles, instanced once.
 */
@interface TriangleBatch : NSObject <ASTrianglePrimitive>
- (TriangleBatch*) initWithTriangles:(Triangle*)triangles
					   triangleCount:(NSUInteger)triangleCount;
@end

/**
 A raytracing primitive that's a vertically-oriented unit square on the YZ plane with the center of its base at (0, 0, 0).
 Used for sprites and moving walls (static walls are shoved into TriangleBatches instead for efficiency).
 */
@interface VerticalQuad : NSObject <ASTrianglePrimitive>
@end

/**
 A raytracing primitive that's a convex polygon on the XY plane at Z=0.
 Used for the tops and bottoms of moving platforms (static floors/ceilings go into TriangleBatches).
 */
@interface MetalPolygonPrimitive : NSObject <ASTrianglePrimitive>

-(MetalPolygonPrimitive *)initWithVertexCount:(NSUInteger)vertexCount
									 vertices:(simd_int2 *)vs
										   uv:(simd_float2*)uv
									  surface:(Surface)surface;

@end

#pragma mark - World geometry types

typedef enum {
	MetalPolygonCeiling,
	MetalPolygonFloor,
	MetalPolygonMedia,
	MetalPolygon_NumTypes,
} MetalPolygonType;

/**
 A horizontal polygon (floor or ceiling).
 Vertices are in world-space, i.e. X=east, Y=south.
 */
@interface MetalPolygon : NSObject

@property (nonatomic, readonly) short index;
@property (nonatomic, readonly) MetalPolygonType type;
@property (nonatomic, readonly) NSUInteger vertexCount;
@property (nonatomic, readonly) simd_int2* vertices;
@property (nonatomic, readonly) simd_float2* uv;
@property (nonatomic, readonly) int height;
@property (nonatomic, readonly) Surface surface;

- (MetalPolygon*) initWithIndex:(short)index
						   type:(MetalPolygonType)type
					vertexCount:(NSUInteger)vertexCount
					   vertices:(simd_int2*)vertices
							 uv:(simd_float2*)uv
						 height:(int)height
						surface:(Surface)surface;

- (void) eachTriangle:(void (^)(Triangle triangle))callback;
- (id<ASTrianglePrimitive>) primitiveForTextureIDs:(NSOrderedSet<NSString*>*)textureIDs;
- (simd_float4x3) instanceTransform;
- (simd_float4x3) transformToPreviousPosition:(MetalPolygon*)previous;
- (simd_float4) tangent;

@end

typedef enum {
	MetalWallPrimary,
	MetalWallSecondary,
	MetalWallTransparent,
	MetalWall_NumTypes,
} MetalWallType;

/**
 A vertical rectangle in the world.
 Vertices are in world-space, i.e. X=east, Y=south.
 Does not correspond 1-1 to Marathon map walls: where those can be "split-side" and have a high and low rect, this is always a single rect.
 */
@interface MetalWall : NSObject

@property (nonatomic, readonly) short index;
@property (nonatomic, readonly) MetalWallType type;
@property (nonatomic, readonly) simd_int2 v0;
@property (nonatomic, readonly) simd_int2 v1;
@property (nonatomic, readonly) int bottom;
@property (nonatomic, readonly) int top;
@property (nonatomic, readonly) simd_float4x2 uv;
@property (nonatomic, readonly) Surface surface;

- (MetalWall*) initWithIndex:(short)index
						type:(MetalWallType)type
						  v0:(simd_int2)v0
						  v1:(simd_int2)v1
					  bottom:(int)bottom
						 top:(int)top
						  uv:(simd_float4x2)uv
					 surface:(Surface)surface;

- (void) eachTriangle:(void (^)(Triangle triangle))callback;
- (simd_float4x3) instanceTransform;
- (simd_float4x3) transformToPreviousPosition:(MetalWall*)previous;
- (simd_float4) tangent;

@end

/**
 An object, e.g. an enemy, powerup or piece of furniture.
 */
@interface MetalSprite : NSObject

@property (nonatomic, readonly) short index;
@property (nonatomic, readonly) simd_float4x2 uv;
@property (nonatomic, readonly) Rect rect;
@property (nonatomic, readonly) simd_int3 position;
@property (nonatomic, readonly) float rotation;
@property (nonatomic, readonly) Surface surface;

- (MetalSprite*) initWithIndex:(short)index
							uv:(simd_float4x2)uv
						  rect:(Rect)rect
					  position:(simd_int3)position
					  rotation:(float)rotation
					   surface:(Surface)surface;

- (void) eachTriangle:(void (^)(Triangle triangle))callback;
- (simd_float4x3) instanceTransform;
- (simd_float4x3) transformToPreviousPosition:(MetalSprite*)previous;

@end

/**
 A screen-space sprite - the player's weapon, possibly other things too(?)
 */
@interface MetalViewerSprite : NSObject

@property (nonatomic, readonly) Rect rect;
@property (nonatomic, readonly) simd_float4x2 uv;
@property (nonatomic, readonly) uint16_t textureIndex;

- (instancetype) initWithRect:(Rect)rect
						   uv:(simd_float4x2)uv
				 textureIndex:(uint16_t)textureIndex;

@end

#endif /* MetalTypes_h */
