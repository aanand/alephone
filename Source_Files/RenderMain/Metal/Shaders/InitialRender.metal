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

	float3 normal = getNormal(initialHitUV, initialHitData, context.normalMaps);
	output.normal = normal;
	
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
		
		float2 refractedHitUV = getUV(refractedHit, refractedData);
		output.diffuseAlbedo = getAlbedo(refractedHitUV, refractedData, context.albedoTextures);
	} else {
		output.diffuseAlbedo = getAlbedo(initialHitUV, initialHitData, context.albedoTextures);
	}
	
	output.specularAlbedo = float3(getSpecularContribution(direction, normal, initialHitData->surface.material));

	float4 currentScreenPosition = worldSpaceToClipSpace(hitPoint, context.uniforms->camera);
	output.depth = currentScreenPosition.z / currentScreenPosition.w;

	{
		float3 previousWorldPosition;
		if (initialHit.user_instance_id > 0) {
			previousWorldPosition = (initialHitData->transformToPreviousPosition * float4(hitPoint, 1.0)).xyz;
		} else {
			previousWorldPosition = hitPoint;
		}
		float4 previousScreenPosition = worldSpaceToClipSpace(previousWorldPosition.xyz, context.uniforms->previousCamera);
		
		float2 currentXY = currentScreenPosition.xy / currentScreenPosition.w;
		float2 previousXY = previousScreenPosition.xy / previousScreenPosition.w;
		float2 motion = (previousXY - currentXY) * float2(context.uniforms->resolution) * float2(0.5, -0.5);
//		motion -= (context.uniforms->previousCamera.jitter - context.uniforms->camera.jitter);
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
