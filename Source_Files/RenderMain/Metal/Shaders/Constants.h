//
//  Constants.h
//  AlephOne
//
//  Created by Aanand Prasad on 16/09/2026.
//

#ifndef Constants_h
#define Constants_h

#include <metal_stdlib>
using namespace metal;


constant float defaultAttenuation = 0.9;
constant float3 defaultAbsorption = float3(0.1, 0.05, 0.01);

constant bool toneMap = true;

constant float weaponFlareMultiplier = 5.0;
constant float flashlightConeRadius = (M_PI_F/4.0);

constant float EMISSION_MULTIPLIER = 10.0;

constant uint samplesPerPixel = 1;
constant uint maxBounces = 2;
constant uint maxAlphaPassthroughs = 10;
constant int denoiseRadius = 1;

constant float rayEpsilon = 0.1;

constant float worldOne = 1024.0;

#endif /* Constants_h */
