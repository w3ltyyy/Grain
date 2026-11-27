#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

/// Стык двух кадров витрины во время свайпа.
///
/// Кадр нарисован шире своей страницы на `bleed` с каждой стороны и сдвинут
/// от своего места на `shift`. Уходит влево — стык у правого края страницы,
/// приходит справа — у левого. У стыка кадр размыт — сильнее по
/// горизонтали, как в движении, и немного по вертикали, чтобы цвета
/// растекались, а не тянулись полосами. Левая кромка широко растворяется
/// поверх соседа: светлое и тёмное перетекают друг в друга, а не встречаются
/// по линии. `amount` — от 0 в покое до 1 на середине свайпа, `smear` —
/// длина смаза у самого стыка в точках.
[[ stitchable ]] half4 seamBlur(float2 position, SwiftUI::Layer layer,
                                float2 size, float bleed, float shift,
                                float amount, float smear) {
    float lead = bleed;
    float trail = size.x - bleed;
    float seam = shift < 0.0 ? trail : lead;

    // Размытие: сильнее всего у стыка, к середине кадра сходит на нет.
    float reach = (trail - lead) * 0.55;
    float falloff = 1.0 - smoothstep(0.0, reach, abs(position.x - seam));
    float radius = smear * amount * falloff * falloff;

    half4 color;
    if (radius < 0.5) {
        color = layer.sample(position);
    } else {
        // Точки по спирали внутри вытянутого эллипса, веса гаснут к краю:
        // мягкое пятно без ступенек и полос. За край слоя не заходим —
        // там пусто, кромка потемнела бы.
        const int taps = 32;
        const float golden = 2.39996323;
        float2 axes = float2(radius, radius * 0.3);
        half4 sum = layer.sample(position);
        half total = 1.0h;
        for (int i = 1; i < taps; i++) {
            float r = sqrt(float(i) / float(taps));
            float a = float(i) * golden;
            float2 p = position + float2(cos(a), sin(a)) * r * axes;
            p.x = clamp(p.x, 0.5, size.x - 0.5);
            p.y = clamp(p.y, 0.5, size.y - 0.5);
            half weight = half(1.0 - r * r * 0.75);
            sum += layer.sample(p) * weight;
            total += weight;
        }
        color = sum / total;
    }

    // Левая кромка растворяется поверх соседа слева — широко, по плавной
    // кривой. Правая — до конца слоя: следующий кадр рисуется поверх неё и
    // сам решает, сколько показать.
    float k = bleed * amount;
    half alpha;
    if (k < 0.5) {
        alpha = half(position.x >= lead ? 1.0 : 0.0);
    } else {
        float t = clamp((position.x - (lead - k)) / (2.0 * k), 0.0, 1.0);
        alpha = half(t * t * t * (t * (t * 6.0 - 15.0) + 10.0));
    }
    if (shift >= 0.0 && position.x > trail) {
        alpha = 0.0h;
    }
    return color * alpha;
}
