#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

// Линза «жидкого стекла»: увеличивает центр, преломляет и слегка
// разводит цвета у края. lens = (x, y, ширина, высота) капсулы в точках слоя.
[[ stitchable ]] half4 liquidLens(
    float2 position,
    SwiftUI::Layer layer,
    float4 lens,
    float magnify,
    float bend,
    float aberration
) {
    float2 ext = lens.zw * 0.5;
    float2 center = lens.xy + ext;
    float radius = ext.y;
    float2 p = position - center;

    // Расстояние до капсулы (отрицательное внутри)
    float2 q = float2(max(abs(p.x) - (ext.x - radius), 0.0) * sign(p.x), p.y);
    float qLen = length(q);
    float dist = qLen - radius;

    if (dist >= 0.0) {
        return layer.sample(position);
    }

    float depth = clamp(-dist / radius, 0.0, 1.0);   // 0 у края, 1 в глубине
    float2 n = qLen > 0.0001 ? q / qLen : float2(0.0);

    // Увеличение плавно нарастает от края к центру
    float w = smoothstep(0.0, 0.45, depth);
    float2 magPos = mix(position, center + p / magnify, w);

    // Преломление в полосе у края (на самом краю равно нулю, чтобы не было шва)
    float band = smoothstep(0.0, 0.10, depth) * (1.0 - smoothstep(0.10, 0.45, depth));
    float2 shift = n * band * bend * radius;

    half4 cr = layer.sample(magPos + shift * (1.0 + aberration));
    half4 cg = layer.sample(magPos + shift);
    half4 cb = layer.sample(magPos + shift * (1.0 - aberration));

    half a = max(cr.a, max(cg.a, cb.a));
    return half4(cr.r, cg.g, cb.b, a);
}
