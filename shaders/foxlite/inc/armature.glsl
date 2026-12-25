// Skinning

// Standard FBX bones-per-vertex count
attribute vec4 foxlite_BoneWeight;
attribute vec4 foxlite_BoneIndex;

uniform sampler2D BONESDATA;
#define BONESDATA_TWIDTH 0.0 // Not needed by texelFetch, and Direct3D shaders with unused uniforms compile twice

uniform bool uSkinned;

#ifdef SPHERICAL_SKINNING
attribute vec4 foxlite_SkinCenter; // Its last value is 0 to turn around it, 1 for the normal skinning and 2 for dual quaternions
attribute vec3 foxlite_SkinOffset;

vec4 boneRotation(mat4 bone, float scale) {
	vec3 x = bone[0].xyz / scale;
	vec3 y = bone[1].xyz / scale;
	vec3 z = bone[2].xyz / scale;
	vec4 q;
	if(x.x + y.y + z.z > 0.0) q = vec4(y.z - z.y, z.x - x.z, x.y - y.x, 1.0 + x.x + y.y + z.z);
	else if(x.x > y.y && x.x > z.z) q = vec4(1.0 + x.x - y.y - z.z, x.y + y.x, z.x + x.z, y.z - z.y);
	else if(y.y > z.z) q = vec4(x.y + y.x, 1.0 - x.x + y.y - z.z, y.z + z.y, z.x - x.z);
	else q = vec4(z.x + x.z, y.z + z.y, 1.0 - x.x - y.y + z.z, x.y - y.x);
	return normalize(q);
}

vec3 rotateBy(vec4 q, vec3 v) {
	return v + 2.0 * cross(q.xyz, cross(q.xyz, v) + q.w * v);
}

mat4 rigidTransform(vec4 q, float scale, vec3 position) {
	return mat4(
		vec4(rotateBy(q, vec3(scale, 0.0, 0.0)), 0.0),
		vec4(rotateBy(q, vec3(0.0, scale, 0.0)), 0.0),
		vec4(rotateBy(q, vec3(0.0, 0.0, scale)), 0.0),
		vec4(position, 1.0)
	);
}

// Joints keep their volume, for two bones
mat4 skinSphere(mat4 a, mat4 b, vec2 weight) {
	float scaleA = length(a[0].xyz);
	float scaleB = length(b[0].xyz);
	vec4 from = boneRotation(a, scaleA);
	vec4 to = boneRotation(b, scaleB);
	float cosine = dot(from, to);
	if(cosine < 0.0) {
		to = -to;
		cosine = -cosine;
	}
	vec2 amount = weight;
	if(cosine < 0.9995) {
		float angle = acos(cosine);
		amount = vec2(sin(angle * weight.x), sin(angle * weight.y)) / sin(angle);
	}
	vec4 q = normalize(from * amount.x + to * amount.y);
	float scale = scaleA * weight.x + scaleB * weight.y;

	vec4 center = vec4(foxlite_SkinCenter.xyz, 1.0);
	vec4 offset = vec4(foxlite_SkinOffset * weight.x * weight.y * 0.5, 0.0);
	vec4 position = a * (center * weight.x + offset) + b * (center * weight.y - offset);
	return rigidTransform(q, scale, position.xyz - rotateBy(q, center.xyz * scale));
}

mat4 skinDual(mat4 a, mat4 b, mat4 c, mat4 d) {
	vec4 scales = vec4(length(a[0].xyz), length(b[0].xyz), length(c[0].xyz), length(d[0].xyz));
	vec4 qa = boneRotation(a, scales.x);
	vec4 qb = boneRotation(b, scales.y);
	vec4 qc = boneRotation(c, scales.z);
	vec4 qd = boneRotation(d, scales.w);
	vec4 weight = foxlite_BoneWeight;
	weight.y *= dot(qa, qb) < 0.0 ? -1.0 : 1.0;
	weight.z *= dot(qa, qc) < 0.0 ? -1.0 : 1.0;
	weight.w *= dot(qa, qd) < 0.0 ? -1.0 : 1.0;
	vec4 q = qa * weight.x + qb * weight.y + qc * weight.z + qd * weight.w;
	// The products of each position and rotation
	vec3 v = (cross(a[3].xyz, qa.xyz) + a[3].xyz * qa.w) * weight.x + (cross(b[3].xyz, qb.xyz) + b[3].xyz * qb.w) * weight.y
		+ (cross(c[3].xyz, qc.xyz) + c[3].xyz * qc.w) * weight.z + (cross(d[3].xyz, qd.xyz) + d[3].xyz * qd.w) * weight.w;
	float w = -dot(a[3].xyz, qa.xyz) * weight.x - dot(b[3].xyz, qb.xyz) * weight.y - dot(c[3].xyz, qc.xyz) * weight.z - dot(d[3].xyz, qd.xyz) * weight.w;
	vec3 position = (v * q.w - q.xyz * w - cross(v, q.xyz)) / dot(q, q);
	return rigidTransform(normalize(q), dot(scales, foxlite_BoneWeight), position);
}
#endif

mat4 blendBones(mat4 a, mat4 b, mat4 c, mat4 d) {
	#ifdef SPHERICAL_SKINNING
	if(foxlite_SkinCenter.w < 0.5) return skinSphere(a, b, foxlite_BoneWeight.xy);
	if(foxlite_SkinCenter.w > 1.5) return skinDual(a, b, c, d);
	#endif
	return a * foxlite_BoneWeight.x + b * foxlite_BoneWeight.y + c * foxlite_BoneWeight.z + d * foxlite_BoneWeight.w;
}

mat4 skin() {
	ivec4 index = ivec4(foxlite_BoneIndex);
	return blendBones(
		fox_textureBufferMat4(BONESDATA, index.x, BONESDATA_TWIDTH),
		fox_textureBufferMat4(BONESDATA, index.y, BONESDATA_TWIDTH),
		fox_textureBufferMat4(BONESDATA, index.z, BONESDATA_TWIDTH),
		fox_textureBufferMat4(BONESDATA, index.w, BONESDATA_TWIDTH)
	);
}