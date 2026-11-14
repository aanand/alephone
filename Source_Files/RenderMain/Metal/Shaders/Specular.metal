//
//  Specular.metal
//  libalephone
//
//  Created by Aanand Prasad on 11/11/2026.
//

#include <metal_stdlib>
using namespace metal;

#include "ShaderTypes.h"
#include "Constants.h"
#include "Utils.h"
#include "Noise.h"
#include "RayTracer.h"

struct SpecularContext {
	constant Uniforms *uniforms;
	constant TextureArgs *emissionMaps;
	constant LightSource *lightSources;
	thread texture2d<float> *normalBuffer;
	uint2 tid;
};

float3 getEmission(RayTracingResult intersection, float3 direction, thread RayTracer &rayTracer, thread SpecularContext &context) {
	return getEmission(intersection,
					   direction,
					   rayTracer,
					   context.uniforms,
					   context.emissionMaps,
					   context.lightSources);
}

float getSpecularContribution(float3 direction, float3 normal, Material material) {
	float f0 = material.f0;
	float LdotH = clamp(dot(direction, -normal), 0.0, 1.0);
	float schlick = f0 + (1.0 - f0) * pow(1.0 - LdotH, 5.0);
	return schlick * (1.0 - material.roughness);
}

float4 collectSpecularSample(float3 xV, float3 nV,
							 float3 incomingDirection,
							 const device RayTracingData *hitData,
							 thread RayTracer &rayTracer,
							 thread SpecularContext &context)
{
	float contribution = getSpecularContribution(incomingDirection, nV, hitData->surface.material);

	if (contribution > 0.0) {
		float3 outgoingDirection = reflect(incomingDirection, nV);
		if (dot(outgoingDirection, hitData->surface.normal) > 0.0) {
			RayTracingResult firstBounceResult = castRay(xV, outgoingDirection, rayTracer);
			if (firstBounceResult.type != intersection_type::none) {
				float3 color = getEmission(firstBounceResult, outgoingDirection, rayTracer, context);
				return float4(color, contribution);
			}
		}
	}

	return float4(0.0);
}

float4 rayTrace(float3 origin, float3 direction, thread RayTracer &rayTracer, thread SpecularContext &context, thread float &seed) {
	RayTracingResult initialRayResult = castRay(origin, direction, rayTracer);
	
	if (initialRayResult.type == intersection_type::none) {
		return float4(0.0);
	}

	const device RayTracingData *initialHitData = getData(initialRayResult, rayTracer);

	if (initialHitData->surface.material.isLandscape) {
		return float4(0.0);
	}
	
	float3 xV = origin + (direction * initialRayResult.distance);
	float3 nV = context.normalBuffer->read(context.tid).xyz * 2.0 - 1.0;

	return collectSpecularSample(xV, nV, direction, initialHitData, rayTracer, context);
}

kernel void Specular(texture2d<float, access::write>                        outImage                  [[ texture(SpecularKernelOutImageIndex)                 ]],
					 texture2d<float>                                       normalBuffer              [[ texture(SpecularKernelNormalTextureIndex)            ]],
					 instance_acceleration_structure                        accelerationStructure     [[ buffer(SpecularKernelAccelerationStructureIndex)     ]],
					 intersection_function_table<triangle_data, instancing> intersectionFunctionTable [[ buffer(SpecularKernelIntersectionFunctionTableIndex) ]],
					 constant Uniforms                                     &uniforms                  [[ buffer(SpecularKernelUniformsIndex)                  ]],
					 const device RayTracingData                           *perInstanceData           [[ buffer(SpecularKernelPerInstanceDataIndex)           ]],
					 constant TextureArgs                                  &emissionMaps              [[ buffer(SpecularKernelEmissionMapsIndex)              ]],
					 constant LightSource                                  &lightSources              [[ buffer(SpecularKernelLightSourcesIndex)              ]],
					          uint2                                         tid                       [[ thread_position_in_grid                              ]])
{
	float2 screenPosition = getScreenPosition(tid, uniforms);
	float seed = getRandomSeed(screenPosition, uniforms.frameNumber);
	float3x3 viewBasis = getViewBasis(uniforms);
	float3 direction = getRayDirection(screenPosition, viewBasis);
	
	intersector<triangle_data, instancing> intersector;
	RayTracer rayTracer{
		.intersector = intersector,
		.accelerationStructure = accelerationStructure,
		.intersectionFunctionTable = intersectionFunctionTable,
		.perInstanceData = perInstanceData,
	};
	
	SpecularContext context = {
		.uniforms = &uniforms,
		.emissionMaps = &emissionMaps,
		.lightSources = &lightSources,
		.normalBuffer = &normalBuffer,
		.tid = tid,
	};

	float4 color = rayTrace(float3(uniforms.camera.origin), direction, rayTracer, context, seed);

	outImage.write(color, tid);
}
