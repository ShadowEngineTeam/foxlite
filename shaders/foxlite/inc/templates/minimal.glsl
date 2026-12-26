#include "foxlite/inc/foxlite.glsl"
#include "foxlite/inc/material.glsl" // for color
#ifdef VERTEX
#include "foxlite/inc/mesh.glsl"
#include "foxlite/inc/armature.glsl"
#endif

#include "foxlite/inc/hooks.glsl"
#pragma foxcode

//////////////////////////// VERTEX SHADER ////////////////////////////
#ifdef VERTEX
#undef mainVert
void mainVert_minimal(void)
{
	foxlite_TexCoordv = transformUV(foxlite_TexCoord);
	foxlite_Colorv = foxlite_Color * color;

	mat4 worldTransform = model;

	// Instancing
	if(uInstanced) {
		#ifndef DISABLE_INSTANCE_COLOR
		foxlite_Colorv *= foxlite_InstanceColor;
		#endif
		worldTransform = worldTransform * foxlite_InstanceTransform;
	}

	vec3 position = foxlite_Position.xyz;
	#ifdef FOX_VERTEX
	FoxVertex foxVertex = FoxVertex(position, foxlite_Normal, foxlite_TexCoordv, foxlite_Colorv);
	vertex(foxVertex);
	position = foxVertex.position;
	foxlite_TexCoordv = foxVertex.uv;
	foxlite_Colorv = foxVertex.color;
	#endif

	mat4 fmodelView = view * worldTransform;
	
	// Skinning
	if(uSkinned) fmodelView = fmodelView * skin();

	gl_Position = projection * fmodelView * vec4(position, 1.0);
}
#define mainVert mainVert_minimal
#endif

/////////////////////////////////////////////////////////////////////////

//////////////////////////// FRAGMENT SHADER ////////////////////////////

#ifdef FRAGMENT
#undef mainFrag
void mainFrag_minimal() {
	#ifndef SOLID
	vec4 albedo = texture2D(bitmap, foxlite_TexCoordv) * foxlite_Colorv;
	#else
	vec4 albedo = foxlite_Colorv;
	#endif
	
	#ifdef FOX_FRAGMENT
	FoxSurface surface = FoxSurface(albedo, vec3(0.0, 0.0, 1.0), foxlite_TexCoordv, uRoughness, uMetallic, uSpecular, vec3(0.0), vec3(1.0), vec3(0.0));
	fragment(surface);
	albedo = vec4(surface.color.rgb + surface.emission, surface.color.a);
	#endif

	#ifdef SHADOW_PASS
	gl_FragData[0] = shadowColor(albedo);
	#else
	gl_FragData[0] = albedo;
	#endif
}
#define mainFrag mainFrag_minimal
#endif
/////////////////////////////////////////////////////////////////////////