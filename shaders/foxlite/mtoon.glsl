// The toon material of VRM models, check FoxVRMLoader
uniform vec3 shadeColor;  // Multiplies the color in the shadow
uniform float shadeShift; // Where the shadow starts, from -1 to 1
uniform float shadeToony; // How sharp its edge is
uniform vec3 rimColor;
uniform float rimPower;
uniform float rimLift;

void shade(inout FoxLight l) {
	// Being in a shadow is the same as facing away
	float level = mix(-1.0, dot(l.normal, l.direction), l.shadow) + shadeShift;
	level = clamp((level + 1.0 - shadeToony) / max(2.0 - 2.0 * shadeToony, 0.001), 0.0, 1.0);
	l.diffuse = mix(shadeColor, vec3(1.0), level) * l.falloff;
	l.specular = vec3(0.0);
	l.shadow = 1.0;
}

void finish(inout vec4 color, FoxSurface s) {
	float rim = clamp(1.0 - dot(s.normal, -normalize(viewPosition.xyz)) + rimLift, 0.0, 1.0);
	color.rgb += pow(rim, max(rimPower, 0.001)) * rimColor;
}
