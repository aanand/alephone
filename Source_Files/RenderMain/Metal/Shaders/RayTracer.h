//
//  RayTracer.h
//  libalephone
//
//  Created by Aanand Prasad on 11/11/2026.
//

#ifndef RayTracer_h
#define RayTracer_h

#include <metal_stdlib>
using namespace metal;
using namespace raytracing;

#include "ShaderTypes.h"
#include "Constants.h"
#include "Utils.h"

typedef intersector<triangle_data, instancing>::result_type RayTracingResult;

struct RayTracer {
	intersector<triangle_data, instancing> intersector;
	instance_acceleration_structure accelerationStructure;
	intersection_function_table<triangle_data, instancing> intersectionFunctionTable;
	const device RayTracingData *perInstanceData;
};

inline const device RayTracingData* getData(thread RayTracingResult &intersection, thread RayTracer &rayTracer) {
	if (intersection.user_instance_id > 0) {
		return rayTracer.perInstanceData + intersection.user_instance_id;
	}
	return (const device RayTracingData*) intersection.primitive_data;
}

inline RayTracingResult castRay(ray ray, uint mask, thread RayTracer &rayTracer) {
	return rayTracer.intersector.intersect(ray, rayTracer.accelerationStructure, mask, rayTracer.intersectionFunctionTable);
}

inline RayTracingResult castRay(ray ray, thread RayTracer &rayTracer) {
	return rayTracer.intersector.intersect(ray, rayTracer.accelerationStructure, MASK_ENABLED, rayTracer.intersectionFunctionTable);
}

inline RayTracingResult castRay(float3 origin, float3 direction, uint mask, thread RayTracer &rayTracer) {
	ray ray;
	ray.origin = origin;
	ray.direction = direction;
	ray.min_distance = rayEpsilon;
	ray.max_distance = INFINITY;

	return castRay(ray, mask, rayTracer);
}

inline RayTracingResult castRay(float3 origin, float3 direction, thread RayTracer &rayTracer) {
	return castRay(origin, direction, MASK_ENABLED, rayTracer);
}

inline bool isVisible(float3 from, float3 to, uint mask, thread RayTracer &rayTracer) {
	ray ray;
	ray.origin = from;
	ray.direction = normalize(to - from);
	ray.min_distance = rayEpsilon;
	ray.max_distance = distance(from, to) - rayEpsilon;
	
	RayTracingResult result = castRay(ray, mask, rayTracer);
	
	return result.type == intersection_type::none;
}

inline bool isVisible(float3 from, float3 to, thread RayTracer &rayTracer) {
	return isVisible(from, to, MASK_ENABLED, rayTracer);
}

inline float3 getEmission(RayTracingResult intersection,
						  float3 direction,
						  thread RayTracer &rayTracer,
						  constant Uniforms *uniforms,
						  constant TextureArgs *emissionMaps,
						  constant LightSource *lightSources)
{
	if (intersection.type == intersection_type::none) {
		return float3(0.0);
	}
	
	const device RayTracingData *data = getData(intersection, rayTracer);
	
	if (data->surface.material.isLandscape) {
		return sampleSky(uniforms->sky, direction);
	}

	if (data->surface.textureIndex > 0) {
		float2 uv = getUV(intersection, data);
		texture2d<float> emissionMap = emissionMaps->textures[data->surface.textureIndex];
		float4 emission = emissionMap.sample(getSampler(data), uv);

		float lightSourceMultiplier = 1.0;
		if (data->surface.lightSourceIndex >= 0) {
			lightSourceMultiplier = lightSources[data->surface.lightSourceIndex].intensity;
		}

		return emission.rgb * emission.a * lightSourceMultiplier * EMISSION_MULTIPLIER;
	}
	
	return float3(0.0);
}

inline float3 getNormal(float2 uv, const device RayTracingData *hitData, constant TextureArgs *normalMaps) {
	if (hitData->surface.textureIndex == 0) {
		return float3(0.0);
	}

	sampler sam = getSampler(hitData);
	float3 texelNormal = normalMaps->textures[hitData->surface.textureIndex].sample(sam, uv).xyz * 2.0 - 1.0;
	float3 surfaceNormal = hitData->surface.normal;
	float4 surfaceTangent = hitData->surface.tangent;
	if (length(surfaceTangent.xyz) <= 0.0) return surfaceNormal;
	
	return projectNormal(texelNormal, surfaceNormal, surfaceTangent);
}

inline float3 getAlbedo(float2 uv, const device RayTracingData *hitData, constant TextureArgs *albedoTextures) {
	if (hitData->surface.textureIndex == 0) {
		return float3(0.0);
	}

	sampler sam = getSampler(hitData);
	return albedoTextures->textures[hitData->surface.textureIndex].sample(sam, uv).rgb;
}

#endif
