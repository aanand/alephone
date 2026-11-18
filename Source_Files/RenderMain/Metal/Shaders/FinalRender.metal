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
						  texture2d<float> albedoTex [[ texture(FinalRenderFragmentShaderAlbedoTextureIndex) ]],
						  texture2d<float> rayTracingTex [[ texture(FinalRenderFragmentShaderRayTracingTextureIndex) ]],
						  texture2d<float> specularTex [[ texture(FinalRenderFragmentShaderSpecularPassTextureIndex) ]],
						  texture2d<float> hudTex [[ texture(FinalRenderFragmentShaderHUDTextureIndex) ]])
{
	constexpr sampler sam(min_filter::nearest, mag_filter::nearest, mip_filter::none);
	
//	if (in.uv.x < 0.5) {
//		if (in.uv.y < 0.5) {
//			return albedoTex.sample(sam, in.uv * 2.0);
//		} else {
//			return rayTracingTex.sample(sam, (in.uv - float2(0.0, 0.5)) * 2.0);
//		}
//	} else {
//		if (in.uv.y < 0.5) {
//			return specularTex.sample(sam, (in.uv - float2(0.5, 0.0)) * 2.0);
//		} else {
//			return hudTex.sample(sam, (in.uv - float2(0.5, 0.5)) * 2.0);
//		}
//	}

	float4 color;

	if (uniforms.fullPathTracing) {
		color = rayTracingTex.sample(sam, in.uv);
	} else {
		color = albedoTex.sample(sam, in.uv) * rayTracingTex.sample(sam, in.uv);
	}
	
	float4 specular = specularTex.sample(sam, in.uv);
	color.rgb += specular.rgb * specular.a;
	
	if (toneMap) {
		color = float4(ToneMapACES(color.rgb), 1.0);
	}
	
	float4 hudColor = hudTex.sample(sam, in.uv);
	color.rgb = color.rgb * (1.0 - hudColor.a) + hudColor.rgb;
	
	return color;
}
