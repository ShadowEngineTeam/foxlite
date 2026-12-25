
// For any custom implementations, use along SHADOW_FILTER_CUSTOM
float sampleShadowCustom(sampler2DShadow tex, vec3 coord, vec2 texelSize);

const vec2 POISSON_5[5] = vec2[5](
	vec2(-0.8350818852979401, -0.4826388224290488), vec2(0.24593728246082208, 0.9588613067368342), vec2(0.7796384216727746, -0.6037360528260651),
	vec2(-0.6437966602266678, 0.692457694761556), vec2(0.45504401297974184, -0.3128321923487644)
);

float sampleShadowPoisson5(sampler2DShadow tex, vec3 coord, vec2 S) {
	float pDepth = 0.0;
	float a = interleavedGradientNoise(ScreenCoord) * 6.28;
	vec2 sc = vec2(sin(a),cos(a));
	vec4 B = vec4(sc.y, sc.x, -sc.x, sc.y);

	// Without a loop it takes much longer to compile
	for(int i = 0; i < 5; ++i) {
		vec2 ofs = POISSON_5[i];
		ofs = vec2(dot(ofs, B.xy), dot(ofs, B.zw)) * S;
		pDepth += shadow2D(tex, vec3(coord.xy + ofs, coord.z)).r;
	}
	return pDepth / 5.0;
}

const vec2 POISSON_18[18] = vec2[18](
	vec2(-0.220147, 0.976896), vec2(-0.735514, 0.693436), vec2(-0.200476, 0.310353),
	vec2(0.180822, 0.454146), vec2(0.292754, 0.937414), vec2(0.564255, 0.207879),
	vec2(0.178031, 0.024583), vec2(0.613912, -0.205936), vec2(-0.385540, -0.070092),
	vec2(0.962838, 0.378319), vec2(-0.886362, 0.032122), vec2(-0.466531, -0.741458),
	vec2(0.006773, -0.574796), vec2(-0.739828, -0.410584), vec2(0.590785, -0.697557),
	vec2(-0.081436, -0.963262), vec2(1.000000, -0.100160), vec2(0.622430, 0.680868)
);

float sampleShadowPoisson18(sampler2DShadow tex, vec3 coord, vec2 S) {
	float pDepth = 0.0;
	float a = interleavedGradientNoise(ScreenCoord) * 6.28;
	vec2 sc = vec2(sin(a),cos(a));
	vec4 B = vec4(sc.y, sc.x, -sc.x, sc.y);

	// Without a loop it takes much longer to compile
	for(int i = 0; i < 18; ++i) {
		vec2 ofs = POISSON_18[i];
		ofs = vec2(dot(ofs, B.xy), dot(ofs, B.zw)) * S;
		pDepth += shadow2D(tex, vec3(coord.xy + ofs, coord.z)).r;
	}
	return pDepth / 18.0;
}

float getShadowFilter(sampler2DShadow tex, vec3 coord, vec2 texelSize) {
	#if defined(SHADOW_FILTER_NONE)
	return shadow2D(tex, coord).r;
	#elif defined(SHADOW_FILTER_CUSTOM)
	return sampleShadowCustom(tex, coord, texelSize);
	#elif defined(SHADOW_FILTER_LQ)
	return sampleShadowPoisson5(tex, coord, texelSize);
	#else
	return sampleShadowPoisson18(tex, coord, texelSize);
	#endif
}