//
//  FinalRender.metal
//  AlephOne
//
//  Created by Aanand Prasad on 16/09/2026.
//

#include <metal_stdlib>
using namespace metal;

#include "ShaderTypes.h"
#include "Constants.h"
#include "Utils.h"

static float3 ToneMapACES(float3 x)
{
	float a = 2.51f;
	float b = 0.03f;
	float c = 2.43f;
	float d = 0.59f;
	float e = 0.14f;
	return saturate((x*(a*x+b))/(x*(c*x+d)+e));
}

fragment float4
finalRenderFragmentShader(ScreenFillingQuadVertex in [[stage_in]],
						  constant Uniforms &uniforms [[ buffer(FinalRenderFragmentShaderUniformsIndex) ]],
						  texture2d<float> worldTex [[ texture(FinalRenderFragmentShaderWorldTextureIndex) ]],
						  texture2d<float> viewerSpriteLayerTex [[ texture(FinalRenderFragmentShaderViewerSpriteLayerTextureIndex) ]],
						  texture2d<float> hudTex [[ texture(FinalRenderFragmentShaderHUDTextureIndex) ]])
{
	constexpr sampler nearest(min_filter::nearest, mag_filter::nearest, mip_filter::none);
	constexpr sampler linear(min_filter::linear, mag_filter::linear, mip_filter::none);
	
//	if (in.uv.x < 0.5) {
//		float2 motion = clamp(albedoTex.sample(nearest, in.uv).rg, -10.0, +10.0) * 0.1;
//		return float4(motion * 0.5 + 0.5, 0.0, 1.0);
//	}

	float4 color = worldTex.sample(nearest, in.uv);
	
	if (toneMap) {
		color = float4(ToneMapACES(color.rgb), 1.0);
	}
	
	float4 viewerSpriteColor = viewerSpriteLayerTex.sample(linear, in.uv);
	color.rgb = mix(color.rgb, viewerSpriteColor.rgb, viewerSpriteColor.a);
	
	float4 hudColor = hudTex.sample(linear, in.uv);
	color.rgb = color.rgb * (1.0 - hudColor.a) + hudColor.rgb;
	
	return color;
}
