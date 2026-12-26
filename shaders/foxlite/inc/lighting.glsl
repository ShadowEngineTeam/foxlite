#ifndef LIGHTING_GLSL
#define LIGHTING_GLSL
#include "foxlite/inc/material.glsl" // For material data
#include "foxlite/inc/sdf3d.glsl"

// Lighting defines
// Note: - Positions must be in View-Space (view * X)
//		 - Directions must be in Inverse View-Space (invView * X)
// Calculations are made in view-space for future deferred lighting implementation

#define LIGHT_DIRECTIONAL 0
#define LIGHT_POINT 1
#define LIGHT_SPOT 2
#define LIGHT_AREA 3

#ifndef MAX_DIRECTIONAL_LIGHTS
	#define MAX_DIRECTIONAL_LIGHTS 4
#endif
#ifndef MAX_POINT_LIGHTS
	#define MAX_POINT_LIGHTS 16
#endif
#ifndef MAX_SPOT_LIGHTS
	#define MAX_SPOT_LIGHTS 8
#endif
#ifndef MAX_AREA_LIGHTS
	#define MAX_AREA_LIGHTS 8
#endif
#define TOTAL_LIGHTS (MAX_DIRECTIONAL_LIGHTS + MAX_POINT_LIGHTS + MAX_SPOT_LIGHTS + MAX_AREA_LIGHTS)

struct DirLight {
	vec4 color;
	vec4 direction;
	vec4 shadowData;
};

struct PointLight {
	vec4 color;
	vec4 position;
	vec4 shadowData;
};

struct SpotLight {
	vec4 color;
	vec4 position;
	vec4 direction;
	vec4 shadowData;
};

struct AreaLight {
	vec4 color;
	vec4 position;
	vec4 direction;
	vec4 sdfData;
	vec4 shadowData;
};

#if MAX_DIRECTIONAL_LIGHTS > 0
	uniform DirLight directionalLights[MAX_DIRECTIONAL_LIGHTS]; //  4*3 = 12 vector units
#endif
#if MAX_POINT_LIGHTS > 0
	uniform PointLight pointLights[MAX_POINT_LIGHTS];			// 16*3 = 48 vector units
#endif
#if MAX_SPOT_LIGHTS > 0
	uniform SpotLight spotLights[MAX_SPOT_LIGHTS];				//  8*5 = 40 vector units
#endif
#if MAX_AREA_LIGHTS > 0
	uniform AreaLight areaLights[MAX_AREA_LIGHTS];				//  8*5 = 40 vector units
#endif
uniform ivec4 lightCount; 									//   +1 = 133 vec4s for lights
															// lightCount: x=directional, y=point, z=spot, w=area


#if !defined(NO_SHADOW_CODE) && !defined(UNSHADED)
#include "foxlite/inc/shadow.glsl"
#endif

#if defined(SHADOW_GLSL) && defined(FRAGMENT)
#define SHADOW_TINT shadowTint
#else
#define SHADOW_TINT 1.0
#endif

uniform vec3 ambientLight;

// For the function that changes each light in simple shaders, check FoxShader.fromCode()
#if defined(FRAGMENT) && defined(FOX_LIGHT)
struct FoxLight {
	vec3 color;
	vec3 direction; // To the light. All of them are in the space of the camera
	vec3 normal;
	vec3 view;      // To the camera
	float falloff;  // How much of it gets here, without the shadow
	float shadow;   // Multiplies the light after this, 0 is in the shadow
	float shininess;
	vec3 diffuse;   // How much of its color the surface gets
	vec3 specular;
};
void shade(inout FoxLight l);

vec3 lightDirectionInfo;
float lightFalloffInfo;
#define LIGHT_INFO(D, F) lightDirectionInfo = -(D); lightFalloffInfo = F;
#define HAS_SHADOW(D, L) (D[ESHADOW_CASTER] >= 0.0)
#define ADD_LIGHT(C, S, L) shadeLight(diffuse, specular, C, S, L, normal, viewPosition, shininess)
#else
#define LIGHT_INFO(D, F)
#define HAS_SHADOW(D, L) (D[ESHADOW_CASTER] >= 0.0 && L.s != 0.0)
#define ADD_LIGHT(C, S, L) addLight(diffuse, specular, C, S * L)
#endif

// https://dev.to/alex_ricciardi/light-interaction-in-computer-graphics-reflection-and-the-blinn-phong-model-opengl-mc9
float blinnPhong(vec3 lightDirection, vec3 viewPos, vec3 normal, float shininess) {
	vec3 viewDirection = normalize(viewPos);
	// Compute specular component using the Blinn-Phong model
	vec3 halfwayDir = normalize(lightDirection + viewDirection); // H
	float specularFactor = pow(max(dot(normal, halfwayDir), 0.0), shininess);
	
	return specularFactor;
}

// Custom light functions, outputs Diffuse and Specular factors from view-space

vec2 directionalLight(vec3 lightDir, vec3 viewPos, vec3 normal, float shininess) {
	float diffuse = max(dot(lightDir, normal)+uScattering, 0.0);
	float specular = blinnPhong(lightDir, viewPos, normal, shininess);
	LIGHT_INFO(lightDir, 1.0)
	return vec2(diffuse, specular); 
}

vec2 pointLight(vec3 lightPos, float radius, float attenuation, vec3 viewPos, vec3 normal, float shininess) {
	vec3 lightDir = -normalize(lightPos.xyz - viewPos);
	float diffuse = max(dot(lightDir, normal)+uScattering, 0.0);
	float specular = blinnPhong(lightDir, viewPos, normal, shininess);
	
	float intensity = 1.0 - clamp(distance(lightPos.xyz, viewPos) / radius, 0.0, 1.0);
	float falloff = pow(intensity, attenuation);
	diffuse *= falloff;
	LIGHT_INFO(lightDir, falloff)
	return vec2(diffuse, specular * diffuse);
}

// https://ogldev.org/www/tutorial21/tutorial21.html
vec2 spotLight(vec3 lightPos, vec3 lightDirection, float range, float angle, float attenuation, vec3 viewPos, vec3 normal, float shininess) {
	vec3 lightDir = -normalize(lightPos - viewPos);
	float spotFactor = dot(lightDir, lightDirection);

	// TODO: Add blur factor: when the cone is closer to the source, blur it less
	spotFactor = step(angle, spotFactor) * clamp((1.0 - (1.0 - spotFactor) * 1.0/(1.0 - angle)) , 0.0, 1.0);
	// Reuse pointLight function since spot is just a constrained version of it
	vec2 omni = pointLight(lightPos, range, attenuation, viewPos, normal, shininess);
	LIGHT_INFO(lightDir, min(lightFalloffInfo * spotFactor, 2.0))
	// Spot blob at surface
	//omni = mix(omni, omni / dist, 0.25);
		
	return min(omni * spotFactor, 2.0);
}

vec2 areaLight(vec3 lightPos, vec3 lightDirection, vec4 sdfData, float range, float attenuation, vec3 viewPos, vec3 normal, float shininess) {
	// Rotation vectors
	mat3 boxBasis = basisFromDirection(lightDirection);

	vec3 boxPos = viewToWorld(lightPos - viewPos);
	boxPos = boxBasis * boxPos;

	float d = getSDF3D(int(sdfData.w), boxPos, sdfData.xyz); // sdBox3D(boxPos, sdfData.xyz);
	float dist = range / max(d, 1.0);
	dist = clamp(dist, 0.0, 1.0);

	vec3 lightDir = -normalize(lightPos.xyz - viewPos);

	float diffuse = max(dot(lightDir, normal)+uScattering, 0.0);
	float specular = blinnPhong(lightDir, viewPos, normal, shininess);
	
	float falloff = pow(dist, attenuation);
	diffuse *= falloff;
	LIGHT_INFO(lightDir, falloff)
	return vec2(diffuse, specular * diffuse);
}	

void addLight(inout vec3 diffuse, inout vec3 specular, vec3 color, vec2 light) {
	#if defined(RIMLIGHT)
	float rimLightIntensity = max(1.0 - dot(normalize(-viewPosition.xyz), modelViewNormal), 0.0);
	rimLightIntensity = pow(rimLightIntensity, rimLightPower);
	rimLightIntensity = smoothstep(rimLightCurve.x, rimLightCurve.y, rimLightIntensity);
	color *= rimLightIntensity;
	#endif

	#ifdef TOONLIGHT_3
	light = floor(light*3.0)/3.0;
	#elif defined(TOONLIGHT_2)
	light = floor(light*2.0)/2.0;
	#endif
	#ifndef NO_DIFFUSE
	diffuse += light.s * color;
	#endif
	#ifndef NO_SPECULAR
	specular += light.t * color;
	#endif
}

#if defined(FRAGMENT) && defined(FOX_LIGHT)
void shadeLight(inout vec3 diffuse, inout vec3 specular, vec3 color, float shadow, vec2 levels, vec3 normal, vec3 viewPosition, float shininess) {
	FoxLight l = FoxLight(color, lightDirectionInfo, -normal, -normalize(viewPosition), lightFalloffInfo, shadow, shininess, vec3(levels.s), vec3(levels.t));
	shade(l);
	diffuse += l.diffuse * l.color * l.shadow;
	specular += l.specular * l.color * l.shadow;
}
#endif

// @param diffuse How much light it got
vec3 light(vec3 unlit, vec3 normal, vec3 viewPosition, vec3 lightSpecular, float shininess, vec3 ambient, out vec3 diffuse) {
	diffuse = ambient;
	vec3 specular = vec3(0);

	// Dynamic iterator values are not supported in some WebGL implementations...
	// So we do this crappy break check

	#if MAX_DIRECTIONAL_LIGHTS > 0
	for(int i = 0; i < MAX_DIRECTIONAL_LIGHTS; ++i) {
		if(i >= lightCount[LIGHT_DIRECTIONAL]) break;
		DirLight L = directionalLights[i];
		vec2 levels = directionalLight(L.direction.xyz, viewPosition, normal, shininess);
		#if defined(SHADOW_GLSL) && defined(FRAGMENT)
		float shadow = 1.0;
		shadowTint = vec3(1.0);
		if(HAS_SHADOW(L.shadowData, levels)) shadow = shadowDirectional(viewPosition, -L.direction.xyz, L.shadowData);
		#else
		const float shadow = 1.0;
		#endif
		ADD_LIGHT(L.color.rgb * SHADOW_TINT, shadow, levels);
	}
	#endif

	#if MAX_POINT_LIGHTS > 0
	for(int i = 0; i < MAX_POINT_LIGHTS; ++i) {
		if(i >= lightCount[LIGHT_POINT]) break;
		PointLight L = pointLights[i];
		vec2 levels = pointLight(L.position.xyz, L.color.w, L.position.w, viewPosition, normal, shininess);
		#if defined(SHADOW_GLSL) && defined(FRAGMENT)
		float shadow = 1.0;
		shadowTint = vec3(1.0);
		if(HAS_SHADOW(L.shadowData, levels)) shadow = shadowPoint(viewPosition, L.position.xyz, L.shadowData);
		#else
		const float shadow = 1.0;
		#endif
		ADD_LIGHT(L.color.rgb * SHADOW_TINT, shadow, levels);
	}
	#endif

	#if MAX_SPOT_LIGHTS > 0
	for(int i = 0; i < MAX_SPOT_LIGHTS; ++i) {
		if(i >= lightCount[LIGHT_SPOT]) break;
		SpotLight L = spotLights[i];
		vec2 levels = spotLight(L.position.xyz, L.direction.xyz, L.color.w, L.direction.w, L.position.w, viewPosition, normal, shininess);
		#if defined(SHADOW_GLSL) && defined(FRAGMENT)
		float shadow = 1.0;
		shadowTint = vec3(1.0);
		if(HAS_SHADOW(L.shadowData, levels)) shadow = shadowSpot(viewPosition, L.position.xyz, L.shadowData);
		#else
		const float shadow = 1.0;
		#endif
		ADD_LIGHT(L.color.rgb * SHADOW_TINT, shadow, levels);
	}
	#endif

	#if MAX_AREA_LIGHTS > 0
	for(int i = 0; i < MAX_AREA_LIGHTS; ++i) {
		if(i >= lightCount[LIGHT_AREA]) break;
		AreaLight L = areaLights[i];
		vec2 levels = areaLight(L.position.xyz, L.direction.xyz, L.sdfData, L.color.w, L.position.w, viewPosition, normal, shininess);
		#if defined(SHADOW_GLSL) && defined(FRAGMENT)
		float shadow = 1.0;
		shadowTint = vec3(1.0);
		if(HAS_SHADOW(L.shadowData, levels)) shadow = shadowPoint(viewPosition, L.position.xyz, L.shadowData);
		#else
		const float shadow = 1.0;
		#endif
		ADD_LIGHT(L.color.rgb * SHADOW_TINT, shadow, levels);
	}
	#endif

	unlit *= diffuse;
	return unlit + specular * lightSpecular;
}

vec3 light(vec3 unlit, vec3 normal, vec3 viewPosition, vec3 lightSpecular, float shininess) {
	vec3 diffuse;
	return light(unlit, normal, viewPosition, lightSpecular, shininess, ambientLight, diffuse);
}
#endif