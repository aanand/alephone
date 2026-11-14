//
//  ScreenFillingQuad.metal
//  libalephone
//
//  Created by Aanand Prasad on 14/11/2026.
//

/**
 A vertex shader for blitting a texture to the screen.
 Renders two triangles that fill the available space.
 Invoke with `[encoder drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:6]`.
 */

#include <metal_stdlib>
using namespace metal;

#import "Utils.h"

constant float2 quadVertices[] = {
	float2(-1, -1),
	float2(-1,  1),
	float2( 1,  1),
	float2(-1, -1),
	float2( 1,  1),
	float2( 1, -1)
};

vertex ScreenFillingQuadVertex
screenFillingQuadShader(unsigned short vid [[vertex_id]])
{
	float2 position = quadVertices[vid];
	float2 textureSpace = position * 0.5f + 0.5f;

	return {
		.position = float4(position, 0.0, 1.0),
		.uv = float2(textureSpace.x, 1.0 - textureSpace.y),
	};
}
