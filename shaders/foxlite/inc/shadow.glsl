#ifndef SHADOW_GLSL
#define SHADOW_GLSL

#ifdef FRAGMENT

// Each shadow is a projector: the matrix from the world to it, then its region in the atlas.
// Lights that go everywhere have 6 of them, one for each side of a cube
#define PROJECTOR_TEXELS 5
uniform sampler2D shadowCasterData;
#define shadowCasterDataSize 0.0 // Not needed by texelFetch, and Direct3D shaders with unused uniforms compile twice

#if MAX_DIRECTIONAL_LIGHTS > 0
	uniform sampler2DShadow shadowtex0; // Directional light shadow atlas
	uniform vec2 shadowtex0size;
	uniform sampler2D shadowtint0;
#endif
#if MAX_POINT_LIGHTS > 0 || MAX_AREA_LIGHTS > 0
	uniform sampler2DShadow shadowtex1; // Point and area light shadow atlas
	uniform vec2 shadowtex1size;
	uniform sampler2D shadowtint1;
#endif
#if MAX_SPOT_LIGHTS > 0
	uniform sampler2DShadow shadowtex2; // Spot light shadow atlas
	uniform vec2 shadowtex2size;
	uniform sampler2D shadowtint2;
#endif

// Colored shadows, the alpha of their textures is how close to the light they are. The depth where it's 0 is 1, except
// in directional lights, it's this one. If it's 0 there aren't any
uniform float shadowTinted;
vec3 shadowTint; // Multiplies the light after calling any of the functions below

// Shadow data, the bias is already in the matrix
#define ESHADOW_CASTER 0
#define ESHADOW_OPACITY 1
#define ESHADOW_BLUR 2
#define ESHADOW_NORMAL_BIAS 3

#include "foxlite/inc/shadow_filters.glsl"

// For shadow clipping
#define outsideBounds(v) any(bvec2(any(lessThan(v, vec2(0))), any(greaterThan(v, vec2(1)))))

// The more the surface is on its side, the more it moves. Everything is in view-space
vec3 normalBias(vec3 pos, vec3 normal, vec3 toLight, float bias) {
	float NdotL = clamp(dot(normal, toLight), 0.0, 1.0);
	return pos + normal * (bias * sqrt(1.0 - NdotL * NdotL));
}

// Same order as the sides of a cubemap
int cubeSide(vec3 direction) {
	vec3 size = abs(direction);
	if(size.x >= size.y && size.x >= size.z) return direction.x > 0.0 ? 0 : 1;
	if(size.y >= size.z) return direction.y > 0.0 ? 2 : 3;
	return direction.z > 0.0 ? 4 : 5;
}

vec3 getShadowTint(sampler2D tints, vec3 coord, float start, vec2 S) {
	vec3 tint = vec3(0.0);
	float a = interleavedGradientNoise(ScreenCoord) * 6.28;
	vec2 sc = vec2(sin(a),cos(a));
	vec4 B = vec4(sc.y, sc.x, -sc.x, sc.y);

	for(int i = 0; i < 5; ++i) {
		vec2 ofs = POISSON_5[i];
		ofs = vec2(dot(ofs, B.xy), dot(ofs, B.zw)) * S;
		vec4 data = texture2DLod(tints, coord.xy + ofs, 0.0);
		tint += start - coord.z < data.a ? data.rgb : vec3(1.0);
	}
	return tint / 5.0;
}

float projectShadow(sampler2DShadow atlas, sampler2D tints, float tintStart, vec2 texelSize, int projector, vec3 worldPosition, vec4 shadowData) {
	int texel = projector * PROJECTOR_TEXELS;
	mat4 viewProjection = mat4(
		fox_textureBufferVec4(shadowCasterData, texel    , shadowCasterDataSize),
		fox_textureBufferVec4(shadowCasterData, texel + 1, shadowCasterDataSize),
		fox_textureBufferVec4(shadowCasterData, texel + 2, shadowCasterDataSize),
		fox_textureBufferVec4(shadowCasterData, texel + 3, shadowCasterDataSize)
	);
	shadowTint = vec3(1.0);
	vec4 clip = viewProjection * vec4(worldPosition, 1.0);
	vec3 coord = clip.xyz / clip.w * 0.5 + 0.5;
	if(clip.w <= 0.0 || coord.z > 1.0 || outsideBounds(coord.xy)) return 1.0;

	vec4 rect = fox_textureBufferVec4(shadowCasterData, texel + 4, shadowCasterDataSize);
	coord.xy = mix(rect.xy, rect.zw, coord.xy); // Atlas rect
	if(shadowTinted > 0.0) shadowTint = mix(vec3(1.0), getShadowTint(tints, coord, tintStart, texelSize * shadowData[ESHADOW_BLUR]), shadowData[ESHADOW_OPACITY]);
	return mix(1.0, getShadowFilter(atlas, coord, texelSize * shadowData[ESHADOW_BLUR]), shadowData[ESHADOW_OPACITY]);
}

// @param toLight Direction to the light in view-space
vec3 shadowPosition(vec3 viewPos, vec3 toLight, vec4 shadowData) {
	vec3 pos = normalBias(viewPos, normalize(modelViewNormal), toLight, shadowData[ESHADOW_NORMAL_BIAS]);
	return (vec4(pos, 1.0) * invView).xyz;
}

#if MAX_DIRECTIONAL_LIGHTS > 0
float shadowDirectional(vec3 viewPos, vec3 toLight, vec4 shadowData) {
	return projectShadow(shadowtex0, shadowtint0, shadowTinted, shadowtex0size, int(shadowData[ESHADOW_CASTER]), shadowPosition(viewPos, toLight, shadowData), shadowData);
}
#endif

#if MAX_POINT_LIGHTS > 0 || MAX_AREA_LIGHTS > 0
float shadowPoint(vec3 viewPos, vec3 lightPos, vec4 shadowData) {
	vec3 pos = shadowPosition(viewPos, normalize(lightPos - viewPos), shadowData);
	int side = cubeSide(pos - (vec4(lightPos, 1.0) * invView).xyz);
	return projectShadow(shadowtex1, shadowtint1, 1.0, shadowtex1size, int(shadowData[ESHADOW_CASTER]) + side, pos, shadowData);
}
#endif

#if MAX_SPOT_LIGHTS > 0
float shadowSpot(vec3 viewPos, vec3 lightPos, vec4 shadowData) {
	return projectShadow(shadowtex2, shadowtint2, 1.0, shadowtex2size, int(shadowData[ESHADOW_CASTER]), shadowPosition(viewPos, normalize(lightPos - viewPos), shadowData), shadowData);
}
#endif

#endif

#endif
