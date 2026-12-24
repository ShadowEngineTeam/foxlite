// What the functions of a simple shader change, check FoxShader.fromCode()

#if defined(VERTEX) && defined(FOX_VERTEX)
struct FoxVertex {
	vec3 position; // In the space of the model, before it's moved by anything
	vec3 normal;
	vec2 uv;
	vec4 color;
};
#endif

#if defined(FRAGMENT) && (defined(FOX_FRAGMENT) || defined(FOX_FINISH))
struct FoxSurface {
	vec4 color;     // With the texture, before the lights
	vec3 normal;    // In the space of the camera
	vec2 uv;        // Only to be read
	float roughness;
	float metallic;
	vec3 specular;
	vec3 emission;  // Added after the lights and the fog
	vec3 ambient;   // How much of the ambient light it gets
	vec3 light;     // How much light it got, only in finish()
};
#endif
