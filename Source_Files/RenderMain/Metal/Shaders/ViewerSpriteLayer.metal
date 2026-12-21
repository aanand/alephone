//
//  ViewerSpriteLayer.metal
//  AlephOne
//
//  Created by Aanand Prasad on 20/12/2026.
//

#include <metal_stdlib>
using namespace metal;

#import "ShaderTypes.h"
#import "Utils.h"

typedef struct {
	float4 position [[ position ]];
	float2 uv;
	uint16_t textureIndex [[ flat ]];
	bool isSubstituteTexture [[ flat ]];
} RasterizerVertex;

vertex RasterizerVertex viewerSpriteLayerVertexShader(constant Uniforms &uniforms [[ buffer(ViewerSpriteLayerVertexShaderUniformsIndex) ]],
													  constant ViewVertex *vertices [[ buffer(ViewerSpriteLayerVertexShaderVerticesIndex) ]],
													  unsigned short vid [[ vertex_id ]])
{
	ViewVertex viewVertex = vertices[vid];
	float2 viewSpacePosition = float2(viewVertex.position) / float2(uniforms.resolution);
	float2 NDC = (viewSpacePosition - 0.5) * float2(2.0, -2.0);
	
	return {
		.position = float4(NDC, 0.0, 1.0),
		.uv = viewVertex.uv,
		.textureIndex = viewVertex.textureIndex,
		.isSubstituteTexture = viewVertex.isSubstituteTexture,
	};
}

fragment float4 viewerSpriteLayerFragmentShader(RasterizerVertex in [[ stage_in ]],
												constant TextureArgs *textures [[ buffer(ViewerSpriteLayerFragmentShaderTexturesIndex) ]])
{
	if (in.textureIndex == 0) {
		return float4(1.0, 0.0, 1.0, 1.0);
	}

	sampler sam = in.isSubstituteTexture ? sampler(min_filter::linear, mag_filter::linear) : sampler(min_filter::nearest, mag_filter::nearest);
	return textures->textures[in.textureIndex].sample(sam, in.uv);
}
