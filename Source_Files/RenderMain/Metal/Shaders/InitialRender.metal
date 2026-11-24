//
//  InitialRender.metal
//  AlephOne
//
//  Created by Aanand Prasad on 16/09/2026.
//

#include <metal_stdlib>
using namespace metal;

#include "ShaderTypes.h"
#include "RayTracer.h"
#include "Utils.h"


// Reorient a world-space position to view-space.
// At pitch=0 and yaw=0, world +X is depth, world +Y is left (or... right? check this), and world +Z is up.
// 1024 world-space units = 1 view-space unit.
float3 fromWorldSpace(float3 worldPosition) {
	return float3(worldPosition.y, worldPosition.z, worldPosition.x) / 1024.0;
}

float4 transform(float3 worldPosition, Camera camera) {
	float4 result = float4(fromWorldSpace(worldPosition - float3(camera.origin)), 1.0);
	result = camera.yawMat * result;
	result = camera.pitchMat * result;
	result = camera.perspectiveMat * result;
	return result;
}

float3 projectNormal(float3 texelNormal, float3 surfaceNormal, float4 surfaceTangent) {
	float3 T = normalize(surfaceTangent.xyz);
	float3 N = normalize(surfaceNormal);
	float3 B = cross(T, N) * surfaceTangent.w;
	float3x3 TBN = float3x3(T, B, N);
	return normalize(TBN * texelNormal);
}

struct InitialRenderContext {
	constant Uniforms *uniforms;
	constant TextureArgs *albedoTextures;
	constant TextureArgs *normalMaps;
};

struct GBuffer {
	float3 diffuseAlbedo;
	float3 specularAlbedo;
	float roughness;
	float depth;
	float3 normal;
	float2 motion;
};

GBuffer castInitialRays(thread RayTracer &rayTracer,
						thread InitialRenderContext &context,
						float3 origin,
						float3 direction)
{
	GBuffer output = {
		.diffuseAlbedo = float3(1.0),
		.specularAlbedo = float3(1.0),
		.roughness = 0.5,
		.depth = 1.0,
		.normal = float3(0.0),
		.motion = float2(0.0),
	};
	
	RayTracingResult initialHit = castRay(origin, direction, rayTracer);
	if (initialHit.type == intersection_type::none) {
		return output;
	}

	const device RayTracingData *initialHitData = getData(initialHit, rayTracer);
	if (initialHitData->surface.material.isLandscape) {
		return output;
	}

	float3 hitPoint = origin + direction * initialHit.distance;
	float2 initialHitUV = getUV(initialHit, initialHitData);
	sampler initialHitSampler = getSampler(initialHitData);

	float3 normal;

	if (initialHitData->surface.textureIndex > 0) {
		float3 texelNormal = context.normalMaps->textures[initialHitData->surface.textureIndex].sample(initialHitSampler, initialHitUV).xyz * 2.0 - 1.0;
		float3 surfaceNormal = initialHitData->surface.normal;
		float4 surfaceTangent = initialHitData->surface.tangent;
		normal = (length(surfaceTangent.xyz) > 0.0) ? projectNormal(texelNormal, surfaceNormal, surfaceTangent) : surfaceNormal;
		output.normal = normal;
	}
	
	if (initialHitData->surface.material.isRefractive) {
		float3 refractedDirection = getRefractedDirection(direction, normal, initialHitData);
		
		RayTracingResult refractedHit = castRay(hitPoint, refractedDirection, rayTracer);
		if (refractedHit.type == intersection_type::none) {
			return output;
		}
		
		const device RayTracingData *refractedData = getData(refractedHit, rayTracer);
		if (refractedData->surface.material.isLandscape) {
			return output;
		}
		
		if (refractedData->surface.textureIndex > 0) {
			float2 refractedHitUV = getUV(refractedHit, refractedData);
			sampler refractedSampler = getSampler(refractedData);
			float3 albedo = context.albedoTextures->textures[refractedData->surface.textureIndex].sample(refractedSampler, refractedHitUV).rgb;
			output.diffuseAlbedo = albedo;
		}
	} else {
		if (initialHitData->surface.textureIndex > 0) {
			float3 albedo = context.albedoTextures->textures[initialHitData->surface.textureIndex].sample(initialHitSampler, initialHitUV).rgb;
			output.diffuseAlbedo = albedo;
		}
	}
	
	output.specularAlbedo = float3(getSpecularContribution(direction, normal, initialHitData->surface.material));

	float4 currentScreenPosition = transform(hitPoint, context.uniforms->camera);
	output.depth = currentScreenPosition.z / currentScreenPosition.w;

	{
		float3 previousWorldPosition;
		if (initialHit.user_instance_id > 0) {
			previousWorldPosition = (initialHitData->transformToPreviousPosition * float4(hitPoint, 1.0)).xyz;
		} else {
			previousWorldPosition = hitPoint;
		}
		float4 previousScreenPosition = transform(previousWorldPosition.xyz, context.uniforms->previousCamera);
		
		float2 currentXY = currentScreenPosition.xy / currentScreenPosition.w;
		float2 previousXY = previousScreenPosition.xy / previousScreenPosition.w;
		float2 motion = (previousXY - currentXY) * float2(context.uniforms->resolution) * float2(0.5, -0.5);
		output.motion = motion;
	}

	return output;
}

kernel void
initialRays(constant Uniforms                                     &uniforms                  [[ buffer(InitialKernelUniformsIndex)                  ]],
			instance_acceleration_structure                        accelerationStructure     [[ buffer(InitialKernelAccelerationStructureIndex)     ]],
			intersection_function_table<triangle_data, instancing> intersectionFunctionTable [[ buffer(InitialKernelIntersectionFunctionTableIndex) ]],
			const device RayTracingData                           *perInstanceData           [[ buffer(InitialKernelPerInstanceDataIndex)           ]],
			constant TextureArgs                                  &albedoTextures            [[ buffer(InitialKernelAlbedoTexturesIndex)            ]],
			constant TextureArgs                                  &normalMaps                [[ buffer(InitialKernelNormalMapsIndex)                ]],
			texture2d<float, access::write>                        diffuseAlbedoTexture      [[ texture(InitialKernelOutputDiffuseAlbedo)           ]],
			texture2d<float, access::write>                        specularAlbedoTexture     [[ texture(InitialKernelOutputSpecularAlbedo)          ]],
			texture2d<float, access::write>                        roughnessTexture          [[ texture(InitialKernelOutputRoughness)               ]],
			texture2d<float, access::write>                        depthTexture              [[ texture(InitialKernelOutputDepth)                   ]],
			texture2d<float, access::write>                        normalTexture             [[ texture(InitialKernelOutputNormal)                  ]],
			texture2d<float, access::write>                        motionTexture             [[ texture(InitialKernelOutputMotion)                  ]],
			uint2                                                  tid                       [[ thread_position_in_grid                             ]])
{
	float2 screenPosition = getScreenPositionUnjittered(tid, uniforms);
	float3x3 viewBasis = getViewBasis(uniforms);
	float3 origin = float3(uniforms.camera.origin);
	float3 direction = getRayDirection(screenPosition, viewBasis);

	intersector<triangle_data, instancing> intersector;
	RayTracer rayTracer{
		.intersector = intersector,
		.accelerationStructure = accelerationStructure,
		.intersectionFunctionTable = intersectionFunctionTable,
		.perInstanceData = perInstanceData,
	};
	
	InitialRenderContext context{
		.uniforms = &uniforms,
		.albedoTextures = &albedoTextures,
		.normalMaps = &normalMaps,
	};
	
	GBuffer output = castInitialRays(rayTracer, context, origin, direction);

	diffuseAlbedoTexture.write(float4(output.diffuseAlbedo, 1.0), tid);
	specularAlbedoTexture.write(float4(output.specularAlbedo, 1.0), tid);
	roughnessTexture.write(float4(output.roughness), tid);
	depthTexture.write(float4(output.depth), tid);
	normalTexture.write(float4(output.normal, 1.0), tid);
	motionTexture.write(float4(output.motion, 1.0, 1.0), tid);
}
