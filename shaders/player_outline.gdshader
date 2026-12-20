shader_type canvas_item;

uniform vec4 outline_color : source_color = vec4(0.93, 0.85, 0.66, 0.7);
uniform float thickness = 4.0;
/// How far the soft glow reaches past the ring, as a multiple of thickness.
uniform float glow_reach = 3.0;
uniform float glow_strength = 0.55;
/// Speed of the light band that travels round the outline.
uniform float shimmer_speed = 1.6;
/// Speed of the breathing pulse on the whole outline.
uniform float pulse_speed = 2.4;
/// The source frame's rectangle in UV space (min.xy, max.xy). The sprite is drawn
/// larger than the frame, and everything outside it counts as empty.
uniform vec4 uv_bounds = vec4(0.0, 0.0, 1.0, 1.0);

float inside(vec2 uv) {
	vec2 in_min = step(uv_bounds.xy, uv);
	vec2 in_max = step(uv, uv_bounds.zw);
	return in_min.x * in_min.y * in_max.x * in_max.y;
}

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

// Only the outline is drawn, never the body: a solid ring hugging the
// silhouette, a soft glow fading out past it, and a few twinkling dots that
// drift outwards.
void fragment() {
	vec2 px = TEXTURE_PIXEL_SIZE;
	vec4 result = vec4(0.0);
	if (texture(TEXTURE, UV).a * inside(UV) <= 0.5) {
		float edge = 0.0;
		float near_body = 0.0;
		float glow = 0.0;
		for (int i = 0; i < 12; i++) {
			float a = float(i) * 0.5235988;
			vec2 dir = vec2(cos(a), sin(a)) * px;
			edge = max(edge, step(0.5, texture(TEXTURE, UV + dir * thickness).a * inside(UV + dir * thickness)));
			edge = max(edge, step(0.5, texture(TEXTURE, UV + dir * thickness * 0.5).a * inside(UV + dir * thickness * 0.5)));
			near_body = max(near_body, step(0.5, texture(TEXTURE, UV + dir * thickness * 2.6).a * inside(UV + dir * thickness * 2.6)));
			// Each ring further out counts for less, so the glow falls off smoothly.
			for (int r = 1; r <= 3; r++) {
				float reach = thickness * (1.0 + glow_reach * float(r) / 3.0);
				float hit = step(0.5, texture(TEXTURE, UV + dir * reach).a * inside(UV + dir * reach));
				glow = max(glow, hit * (1.0 - float(r - 1) / 3.0));
				// The first glow ring sits at twice the thickness, which is also where
				// the dots look for the body, so its sample does double duty.
				if (r == 1 && glow_reach == 3.0) {
					near_body = max(near_body, hit);
				}
			}
		}

		float pulse = 0.82 + 0.18 * sin(TIME * pulse_speed);
		// A brighter band sweeping diagonally across the sprite.
		float band = sin((UV.x + UV.y) * 6.0 - TIME * shimmer_speed * 3.0);
		float shimmer = smoothstep(0.6, 1.0, band);

		if (edge > 0.5) {
			vec3 lit = mix(outline_color.rgb, vec3(1.0, 0.97, 0.9), shimmer * 0.7);
			result = vec4(lit, outline_color.a * pulse + shimmer * 0.2);
		} else {
			vec3 lit = outline_color.rgb;
			result = vec4(lit, glow * glow_strength * outline_color.a * pulse * (0.75 + shimmer * 0.5));
			// Dots ride slowly outwards and twinkle, each on its own phase.
			vec2 cell_pos = UV / px / (thickness * 1.8) + vec2(0.0, -TIME * 0.35);
			vec2 cell = floor(cell_pos);
			float seed = hash(cell);
			float twinkle = 0.5 + 0.5 * sin(TIME * 3.0 + seed * 6.2831);
			if (near_body > 0.5 && seed > 0.8 && distance(fract(cell_pos), vec2(0.5)) < 0.22 * (0.6 + 0.4 * twinkle)) {
				result = vec4(outline_color.rgb, outline_color.a * (0.5 + 0.5 * twinkle));
			}
		}
	}
	COLOR = result;
}
