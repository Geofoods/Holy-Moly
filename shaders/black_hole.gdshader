shader_type canvas_item;

// A swirling black hole: a pitch-black core ringed by a thin lensed rim, with
// spiral arms of purple and pink gas winding in towards it and a scatter of
// stars carried round on the flow. Drawn on a square quad, centred.

/// Radius of the black core as a fraction of the quad's half-width.
uniform float core = 0.2;
uniform float spin_speed = 0.28;
uniform float intensity = 1.0;

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

float fbm(vec2 p) {
	float v = 0.0;
	float amp = 0.5;
	for (int i = 0; i < 5; i++) {
		v += amp * vnoise(p);
		p = p * 2.03 + vec2(17.0, 9.0);
		amp *= 0.5;
	}
	return v;
}

void fragment() {
	vec2 p = (UV - 0.5) * 2.0;
	float r = length(p);
	float a = atan(p.y, p.x);

	// The flow winds tighter the closer it gets, and turns over time.
	float twist = a + 2.6 / (r + 0.22) - TIME * spin_speed;
	vec2 flow = vec2(cos(twist), sin(twist));

	// Streaky arms: noise stretched along the spiral, not across it.
	float arms = fbm(flow * 1.7 + vec2(r * 2.2, -TIME * 0.05));
	float streaks = fbm(flow * 3.4 + vec2(r * 7.0, TIME * 0.03));
	float gas = clamp(arms * 1.5 + streaks * 0.5 - 0.28, 0.0, 1.0);

	// Fades out smoothly towards the edge and builds up towards the core.
	float falloff = 1.0 - smoothstep(core, 1.0, r);
	float density = pow(falloff, 0.85) * gas * 1.45;
	float closeness = 1.0 - smoothstep(core, 0.9, r);

	vec3 deep = vec3(0.16, 0.04, 0.38);
	vec3 violet = vec3(0.5, 0.16, 0.98);
	vec3 pink = vec3(0.92, 0.4, 0.95);
	vec3 blue = vec3(0.25, 0.32, 1.0);
	vec3 col = mix(deep, violet, smoothstep(0.1, 0.55, gas));
	col = mix(col, blue, smoothstep(0.5, 0.85, streaks) * 0.65);
	col = mix(col, pink, closeness * smoothstep(0.35, 0.9, gas) * 0.9);

	// The rim: a thin bright ring hugging the core, brighter on one side the
	// way a spinning disk is.
	float rim_r = core * 1.07;
	float rim = exp(-pow((r - rim_r) / (core * 0.06), 2.0));
	float side = 0.55 + 0.45 * sin(a - 0.9);
	float glow = exp(-pow((r - rim_r) / (core * 0.35), 2.0));
	vec3 rim_col = mix(vec3(0.85, 0.45, 1.0), vec3(1.0, 0.9, 1.0), side * side);
	col += rim_col * rim * (0.7 + 0.8 * side) + pink * glow * 0.35;

	// Stars dragged round with the flow, a little brighter near the centre.
	vec2 star_cell = vec2(twist * 5.5, r * 26.0);
	vec2 cell_id = floor(star_cell);
	vec2 cell_uv = fract(star_cell) - 0.5;
	float seed = hash21(cell_id);
	float star = step(0.93, seed) * smoothstep(0.34, 0.0, length(cell_uv * vec2(0.55, 1.0)));
	float twinkle = 0.6 + 0.4 * sin(TIME * 3.0 + seed * 40.0);
	col += vec3(1.0, 0.95, 1.0) * star * twinkle * falloff * 1.3;

	float alpha = clamp(density * 1.1 + rim * 0.9 + glow * 0.28 + star * falloff * 0.9, 0.0, 1.0);
	col *= intensity;

	// The core is pure black and fully opaque, with a soft edge.
	float inside = 1.0 - smoothstep(core * 0.97, core * 1.02, r);
	col = mix(col, vec3(0.0), inside);
	alpha = mix(alpha, 1.0, inside);

	// Nothing is drawn past the quad's inscribed circle.
	alpha *= 1.0 - smoothstep(0.96, 1.0, r);
	COLOR = vec4(col, alpha);
}
