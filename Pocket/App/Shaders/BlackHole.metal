// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

/// Throw's black hole bends the page around it, as gravity bends light:
/// each pixel shows what lies a little farther out and turned a little,
/// so the page looks drawn in and slowly wound towards the hole. The pull
/// falls off with distance and is gone a few radii away.
/// SwiftUI `layerEffect`; `center` and `radius` in the layer's points.
[[ stitchable ]] half4 blackHoleLens(float2 position, SwiftUI::Layer layer, float2 center, float radius, float strength) {
    float2 offset = position - center;
    float distance = length(offset);
    if (strength <= 0.0 || distance < 0.5) return layer.sample(position);
    float reach = radius * 3.2;
    float fall = clamp(1.0 - (distance - radius) / reach, 0.0, 1.0);
    fall *= fall;
    float pull = strength * radius * radius / max(distance, radius) * fall;
    float swirl = strength * 0.35 * fall;
    float2 direction = offset / distance;
    float s = sin(swirl), c = cos(swirl);
    float2 turned = float2(direction.x * c - direction.y * s, direction.x * s + direction.y * c);
    return layer.sample(center + turned * (distance + pull));
}
