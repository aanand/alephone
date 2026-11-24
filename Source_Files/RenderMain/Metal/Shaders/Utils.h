//
//  Utils.h
//  AlephOne
//
//  Created by Aanand Prasad on 16/09/2026.
//

#ifndef Utils_h
#define Utils_h

#include <metal_stdlib>
using namespace metal;
using namespace raytracing;

#include "ShaderTypes.h"
#include "Constants.h"

struct TextureArgs {
	array<texture2d<float>, MAX_TEXTURES> textures [[id(0)]];
};

struct ScreenFillingQuadVertex {
	float4 position [[position]];
	float2 uv;
};

inline float radians(float degrees) {
	return degrees * 8.0 * atan(1.0) / 360.0;
}

// Reorient a world-space position to Metal-space.
// At pitch=0 and yaw=0, world +X is depth, world +Y is right, and world +Z is up.
// 1024 world-space units = 1 Metal-space unit.
inline float3 worldSpaceToMetalSpace(float3 worldPosition) {
	return float3(worldPosition.y, worldPosition.z, worldPosition.x) / 1024.0;
}

inline float4 worldSpaceToClipSpace(float3 worldPosition, Camera camera) {
	float4 result = float4(worldSpaceToMetalSpace(worldPosition - float3(camera.origin)), 1.0);
	result = camera.yawMat * result;
	result = camera.pitchMat * result;
	result = camera.perspectiveMat * result;
	return result;
}

// Screen position in [0, 1], with positive Y = down
inline float2 getScreenPosition(uint2 tid, constant Uniforms &uniforms) {
	float2 deltaXY = float2(1.0) / float2(uniforms.resolution);
	return (float2(tid) + uniforms.camera.jitter) * deltaXY;
}

inline float2 getScreenPositionUnjittered(uint2 tid, constant Uniforms &uniforms) {
	float2 deltaXY = float2(1.0) / float2(uniforms.resolution);
	return float2(tid) * deltaXY;
}

// World-space vectors representing view-space X, Y and Z, with X and Y scaled to the frustum
inline float3x3 getViewBasis(constant Uniforms &uniforms) {
	float frustumWidth = tan(radians(uniforms.camera.fov/2));
	float frustumHeight = frustumWidth * uniforms.resolution.y / uniforms.resolution.x;
	
	// View-space directions, which then get transformed by the matrices (which expect view-space), then transposed to world-space.
	// This should probably all be reworked somehow
	float4 right   = float4(1.0, 0.0, 0.0, 1.0) * frustumWidth;
	float4 up      = float4(0.0, 1.0, 0.0, 1.0) * frustumHeight;
	float4 forward = float4(0.0, 0.0, 1.0, 1.0);

	right   = uniforms.camera.rotateDirectionMat * right;
	up      = uniforms.camera.rotateDirectionMat * up;
	forward = uniforms.camera.rotateDirectionMat * forward;

	return float3x3(right.zxy, up.zxy, forward.zxy);
}

// Ray direction in world-space
inline float3 getRayDirection(float2 screenPosition, float3x3 viewBasis) {
	// Screen position in [-1, 1], with positive Y = up
	float2 uv = screenPosition * 2.0 - 1.0;
	uv.y = -uv.y;
	
	return normalize(uv.x * viewBasis[0] +
					 uv.y * viewBasis[1] +
					 viewBasis[2]);
}

inline float2 getTriangleUV(float2 coordinates,
							float2 uv0, float2 uv1, float2 uv2)
{
	float3 bary = float3(1.0 - coordinates.x - coordinates.y,
						 coordinates.x,
						 coordinates.y);
	
	return uv0 * bary.x + uv1 * bary.y + uv2 * bary.z;
}

inline float2 getUV(float2 coordinates,
					unsigned int primitiveIndex,
					unsigned int instanceIndex,
					const device RayTracingData *data)
{
	if (instanceIndex > 0) {
		return getTriangleUV(coordinates, data->uv[0], data->uv[primitiveIndex+1], data->uv[primitiveIndex+2]);
	}
	return getTriangleUV(coordinates, data->uv[0], data->uv[1], data->uv[2]);
}

inline float2 getUV(thread intersector<triangle_data, instancing>::result_type &intersection,
					const device RayTracingData *data)
{
	return getUV(intersection.triangle_barycentric_coord,
				 intersection.primitive_id,
				 intersection.user_instance_id,
				 data);
}

inline float3 sampleSky(Sky sky, float3 direction) {
	if (sky.hasSun) {
		float cosThetaToSun = dot(direction, sky.sunPosition);
		if (acos(cosThetaToSun) < sky.sunRadius) {
			return sky.sunEmission;
		}
	}
	
	float cosThetaToTop = dot(direction, float3(0.0, 0.0, 1.0));
	return mix(sky.bottomEmission, sky.topEmission, cosThetaToTop * 0.5 + 0.5);
}

inline float3 getPlayerLightPosition(float3 forward, constant Uniforms *uniforms) {
	return float3(uniforms->camera.origin) + (forward * 128.0) + float3(0.0, 0.0, -64.0);
}

inline float getPlayerLightIntensity(constant Uniforms *uniforms, float3 forward, float3 hitPoint) {
	float weaponFlare = uniforms->weaponFlare * weaponFlareMultiplier;

	float3 lightToHitPoint = hitPoint - getPlayerLightPosition(forward, uniforms);
	float angleFromCenter = acos(dot(normalize(lightToHitPoint), forward));
	float flashlightAngleWeight = 1.0 - clamp(angleFromCenter/flashlightConeRadius, 0.0, 1.0);
	float flashlight = uniforms->flashlight * flashlightAngleWeight;

	return weaponFlare + flashlight;
}

inline float3 getRefractedDirection(float3 direction, float3 normal, const device RayTracingData *hitData) {
	float refractiveIndex = hitData->surface.material.refractiveIndex;
	bool isEntering = dot(direction, hitData->surface.normal) < 0.0;

	float3 refractionNormal = isEntering ? normal : -normal;
	float eta = isEntering ? 1.0/refractiveIndex : refractiveIndex;

	float3 refractedDirection = refract(direction, refractionNormal, eta);
	if (length(refractedDirection) < 0.5) {
		refractedDirection = reflect(direction, refractionNormal);
	}
	
	return refractedDirection;
}

inline float getSpecularContribution(float3 direction, float3 normal, Material material) {
	float f0 = material.f0;
	float LdotH = clamp(dot(direction, -normal), 0.0, 1.0);
	float schlick = f0 + (1.0 - f0) * pow(1.0 - LdotH, 5.0);
	return schlick * (1.0 - material.roughness);
}

inline sampler getSampler(const device RayTracingData *data) {
	return data->surface.material.isSubstituteTexture ?
		sampler(mag_filter::linear, min_filter::linear, address::repeat) :
		sampler(mag_filter::nearest, min_filter::linear, address::repeat);
}

inline float3 projectNormal(float3 texelNormal, float3 surfaceNormal, float4 surfaceTangent) {
	float3 T = normalize(surfaceTangent.xyz);
	float3 N = normalize(surfaceNormal);
	float3 B = cross(T, N) * surfaceTangent.w;
	float3x3 TBN = float3x3(T, B, N);
	return normalize(TBN * texelNormal);
}

#endif /* Utils_h */
