// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

/// Throw's black hole pulls the page in around it, as gravity bends light:
/// within three radii each pixel shows what lies a little farther out, so
/// things look drawn towards the hole (no turning). `shock` (0 → 1) sends a
/// ripple outwards as the hole closes. SwiftUI `layerEffect`; `center` and
/// `radius` in the layer's points.
[[ stitchable ]] half4 throwLens(float2 position, SwiftUI::Layer layer, float2 center, float radius,
                                 float strength, float shock) {
    float2 offset = position - center;
    float distance = length(offset);
    if (distance < 0.5) return layer.sample(position);
    float2 direction = offset / distance;
    float reach = radius * 3.0;
    float t = clamp(distance / reach, 0.0, 1.0);
    float bump = 1.0 - t * t;
    float sampled = distance * (1.0 + 0.6 * strength * bump * bump);
    if (shock > 0.0 && shock < 1.0) {
        float ring = mix(radius, radius * 4.0, shock);
        float band = (distance - ring) / 26.0;
        sampled -= 12.0 * (1.0 - shock) * exp(-band * band);
    }
    return layer.sample(center + direction * sampled);
}
