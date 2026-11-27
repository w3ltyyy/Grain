#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

/// Стык двух кадров витрины во время свайпа.
///
/// Кадр нарисован шире своей страницы на `bleed` с каждой стороны и сдвинут
/// от своего места на `shift`. Уходит влево — стык у правого края страницы,
/// приходит справа — у левого. У стыка кадр смазан по горизонтали, как в
/// движении, а его левая кромка плавно растворяется поверх соседа: кадры
/// перетекают друг в друга. `amount` — от 0 в покое до 1 на середине
/// свайпа, `smear` — длина смаза у самого стыка в точках.
[[ stitchable ]] half4 seamBlur(float2 position, SwiftUI::Layer layer,
                                float2 size, float bleed, float shift,
                                float amount, float smear) {
    float lead = bleed;
    float trail = size.x - bleed;
    float seam = shift < 0.0 ? trail : lead;

    // Смаз: длиннее всего у стыка, к середине кадра сходит на нет.
    float reach = (trail - lead) * 0.42;
    float falloff = 1.0 - smoothstep(0.0, reach, abs(position.x - seam));
    float radius = smear * amount * falloff * falloff;

    half4 color;
    if (radius < 0.5) {
        color = layer.sample(position);
    } else {
        // Треугольные веса — смаз без ступенек. За край слоя не заходим:
        // там пусто, кромка потемнела бы.
        const int taps = 12;
        half4 sum = half4(0.0);
        half total = 0.0h;
        for (int i = -taps; i <= taps; i++) {
            float t = float(i) / float(taps);
            float x = clamp(position.x + radius * t, 0.5, size.x - 0.5);
            half weight = half(1.0 - abs(t) * 0.85);
            sum += layer.sample(float2(x, position.y)) * weight;
            total += weight;
        }
        color = sum / total;
    }

    // Левая кромка растворяется поверх соседа слева. Правая — до конца
    // слоя: следующий кадр рисуется поверх неё и сам решает, сколько
    // показать.
    float k = bleed * amount;
    half alpha = k < 0.5
        ? half(position.x >= lead ? 1.0 : 0.0)
        : half(smoothstep(lead - k, lead + k, position.x));
    if (shift >= 0.0 && position.x > trail) {
        alpha = 0.0h;
    }
    return color * alpha;
}
