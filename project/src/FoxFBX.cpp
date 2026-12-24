#include "FoxFBX.h"

#include "ufbx.h"

#include <limits.h>
#include <math.h>
#include <stdio.h>
#include <string.h>

#include <algorithm>
#include <map>
#include <memory>
#include <set>
#include <string>
#include <vector>

typedef std::string Json;

static std::string output;
static std::string lastError;

static Json number(double v)
{
	if (!isfinite(v))
		v = 0;
	char text[32];
	snprintf(text, sizeof(text), "%.9g", v);
	return text;
}

static Json quote(const std::string &s)
{
	Json json = "\"";
	for (unsigned char c : s)
	{
		if (c == '"' || c == '\\')
			json += '\\';
		if (c < 0x20)
		{
			char text[8];
			snprintf(text, sizeof(text), "\\u%04x", c);
			json += text;
		}
		else
			json += (char)c;
	}
	return json + '"';
}

static std::string encodeUri(const std::string &s)
{
	std::string uri;
	for (unsigned char c : s)
	{
		if (c >= 0x80 || (c >= '0' && c <= '9') || (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || strchr("-_.~/:", c))
			uri += c == 0 ? '_' : (char)c;
		else
		{
			char text[8];
			snprintf(text, sizeof(text), "%%%02X", c);
			uri += text;
		}
	}
	return uri;
}

static Json array(const std::vector<Json> &items)
{
	Json json = "[";
	for (size_t i = 0; i < items.size(); ++i)
		json += (i ? "," : "") + items[i];
	return json + "]";
}

static Json numbers(std::initializer_list<double> values)
{
	std::vector<Json> items;
	for (double v : values)
		items.push_back(number(v));
	return array(items);
}

static std::string toString(ufbx_string s)
{
	return std::string(s.data, s.length);
}

struct Vertex
{
	float position[3];
	float normal[3];
	float uv[2];
	float color[4];
	uint16_t joints[4];
	float weights[4];
	uint32_t source; // The vertex of the file, for the shapes
};

struct Converter
{
	const ufbx_scene *scene;
	std::string binary;
	std::vector<Json> views, accessors, images, textures, materials, meshes, nodes, animations, lights, sceneNodes;
	Json skin;
	std::vector<Json> joints;
	std::string inverseBinds;
	int skinIndex = -1;

	std::set<std::string> names;
	std::map<const ufbx_node *, int> nodeIndices;       // In glTF
	std::map<const ufbx_node *, int> meshNodeIndices;   // The ones that have the mesh, as the skinned ones are somewhere else
	std::map<const ufbx_texture *, int> textureIndices;
	std::vector<std::pair<const ufbx_node *, ufbx_matrix>> bones;
	std::map<const ufbx_mesh *, int> meshIndices;

	std::string unique(std::string name, const char *otherwise)
	{
		if (name.empty())
			name = otherwise;
		std::string result = name;
		for (int i = 1; !names.insert(result).second; ++i)
		{
			char suffix[16];
			snprintf(suffix, sizeof(suffix), ".%03d", i);
			result = name + suffix;
		}
		return result;
	}

	int addView(const void *data, size_t size)
	{
		while (binary.size() % 4)
			binary += '\0';
		views.push_back("{\"buffer\":0,\"byteOffset\":" + std::to_string(binary.size()) + ",\"byteLength\":" + std::to_string(size) + "}");
		binary.append((const char *)data, size);
		return (int)views.size() - 1;
	}

	int addAccessor(const void *data, size_t size, size_t count, int type, const char *components, const Json &extra = "")
	{
		accessors.push_back("{\"bufferView\":" + std::to_string(addView(data, size)) + ",\"componentType\":" + std::to_string(type) + ",\"count\":" + std::to_string(count) + ",\"type\":\"" + components + "\"" + extra + "}");
		return (int)accessors.size() - 1;
	}

	int addFloats(const std::vector<float> &values, int components, const Json &extra = "")
	{
		static const char *types[] = {"", "SCALAR", "VEC2", "VEC3", "VEC4"};
		return addAccessor(values.data(), values.size() * 4, values.size() / components, 5126, types[components], extra);
	}

	int addTimes(const std::vector<float> &times)
	{
		return addFloats(times, 1, ",\"min\":[" + number(times.front()) + "],\"max\":[" + number(times.back()) + "]");
	}

	// ------------- Materials -------------

	int addTexture(const ufbx_texture *texture)
	{
		if (texture == nullptr)
			return -1;
		if (texture->file_textures.count > 0)
			texture = texture->file_textures.data[0];
		auto found = textureIndices.find(texture);
		if (found != textureIndices.end())
			return found->second;

		std::string path = toString(texture->relative_filename);
		if (path.empty())
			path = toString(texture->filename);
		std::replace(path.begin(), path.end(), '\\', '/');
		std::string name = path.substr(path.find_last_of('/') + 1);

		ufbx_blob content = texture->content;
		if (content.size == 0 && texture->video != nullptr)
			content = texture->video->content;

		int index = -1;
		if (content.size > 0)
		{
			int view = addView(content.data, content.size);
			images.push_back("{\"name\":" + quote(unique(name, "Image")) + ",\"bufferView\":" + std::to_string(view) + "}");
		}
		else if (!path.empty())
			images.push_back("{\"uri\":" + quote(encodeUri(path)) + "}");
		else
			return textureIndices[texture] = -1;

		bool clampU = texture->wrap_u == UFBX_WRAP_CLAMP, clampV = texture->wrap_v == UFBX_WRAP_CLAMP;
		textures.push_back("{\"source\":" + std::to_string(images.size() - 1) + ",\"sampler\":" + std::to_string((clampU ? 1 : 0) + (clampV ? 2 : 0)) + "}");
		index = (int)textures.size() - 1;
		return textureIndices[texture] = index;
	}

	static ufbx_texture *textureOf(const ufbx_material_map &a, const ufbx_material_map &b)
	{
		if (a.texture != nullptr && a.texture_enabled)
			return a.texture;
		return b.texture != nullptr && b.texture_enabled ? b.texture : nullptr;
	}

	void addMaterial(const ufbx_material *material)
	{
		const ufbx_material_pbr_maps &pbr = material->pbr;
		const ufbx_material_fbx_maps &fbx = material->fbx;
		Json json = "{\"name\":" + quote(unique(toString(material->name), "Material"));

		int color = addTexture(textureOf(pbr.base_color, fbx.diffuse_color));
		int normal = addTexture(textureOf(pbr.normal_map, fbx.normal_map));
		int emission = addTexture(textureOf(pbr.emission_color, fbx.emission_color));

		double opacity = pbr.opacity.has_value ? pbr.opacity.value_components >= 3 ? pbr.opacity.value_vec3.x : pbr.opacity.value_real : 1;
		bool hasAlphaTexture = textureOf(pbr.opacity, fbx.transparency_color) != nullptr;
		// Some exporters write the texture as the opacity too, with a value of 0
		if (hasAlphaTexture || opacity <= 0)
			opacity = 1;

		ufbx_vec3 base = pbr.base_color.has_value ? pbr.base_color.value_vec3 : ufbx_vec3{1, 1, 1};
		double factor = pbr.base_factor.has_value ? pbr.base_factor.value_real : 1;
		if (color >= 0) // The color is only used without a texture
			base = {1, 1, 1}, factor = 1;

		json += ",\"pbrMetallicRoughness\":{\"baseColorFactor\":" + numbers({base.x * factor, base.y * factor, base.z * factor, opacity});
		if (color >= 0)
			json += ",\"baseColorTexture\":{\"index\":" + std::to_string(color) + "}";
		json += ",\"metallicFactor\":" + number(pbr.metalness.has_value && pbr.metalness.texture == nullptr ? pbr.metalness.value_real : 0);
		json += ",\"roughnessFactor\":" + number(pbr.roughness.has_value && pbr.roughness.texture == nullptr ? pbr.roughness.value_real : 1) + "}";
		if (normal >= 0)
			json += ",\"normalTexture\":{\"index\":" + std::to_string(normal) + "}";

		ufbx_vec3 glow = pbr.emission_color.has_value ? pbr.emission_color.value_vec3 : ufbx_vec3{0, 0, 0};
		double strength = pbr.emission_factor.has_value ? pbr.emission_factor.value_real : 1;
		if (emission >= 0)
		{
			json += ",\"emissiveTexture\":{\"index\":" + std::to_string(emission) + "}";
			glow = {1, 1, 1};
		}
		json += ",\"emissiveFactor\":" + numbers({glow.x * strength, glow.y * strength, glow.z * strength});

		if (opacity < 1)
			json += ",\"alphaMode\":\"BLEND\"";
		else if (hasAlphaTexture)
			json += ",\"alphaMode\":\"MASK\"";
		json += Json(",\"doubleSided\":") + (material->features.double_sided.enabled ? "true" : "false") + "}";
		materials.push_back(json);
	}

	// ------------- Meshes -------------

	int getBone(const ufbx_node *node, const ufbx_matrix &bindToWorld)
	{
		for (size_t i = 0; i < bones.size(); ++i)
		{
			if (bones[i].first != node)
				continue;
			double difference = 0;
			for (int k = 0; k < 12; ++k)
				difference = std::max(difference, (double)fabs(bones[i].second.v[k] - bindToWorld.v[k]));
			if (difference < 0.001)
				return (int)i;
		}
		bones.push_back({node, bindToWorld});
		return (int)bones.size() - 1;
	}

	static bool isSkinned(const ufbx_mesh *mesh)
	{
		return mesh->skin_deformers.count > 0 && mesh->skin_deformers.data[0]->clusters.count > 0;
	}

	static std::vector<const ufbx_blend_channel *> getChannels(const ufbx_mesh *mesh)
	{
		std::vector<const ufbx_blend_channel *> channels;
		for (const ufbx_blend_deformer *deformer : mesh->blend_deformers)
			for (const ufbx_blend_channel *channel : deformer->channels)
				if (channel->target_shape != nullptr)
					channels.push_back(channel);
		return channels;
	}

	int addMesh(const ufbx_mesh *mesh)
	{
		auto found = meshIndices.find(mesh);
		if (found != meshIndices.end())
			return found->second;

		const ufbx_skin_deformer *skin = isSkinned(mesh) ? mesh->skin_deformers.data[0] : nullptr;
		std::vector<int> clusterBones;
		ufbx_matrix toWorld = ufbx_identity_matrix, normalToWorld = ufbx_identity_matrix;
		if (skin != nullptr)
		{
			// All the skinned meshes are moved to where they were when they were bound, so they can share the bones
			bool isFirst = true;
			for (const ufbx_skin_cluster *cluster : skin->clusters)
			{
				if (isFirst && cluster->bone_node != nullptr)
				{
					toWorld = ufbx_matrix_mul(&cluster->bind_to_world, &cluster->geometry_to_bone);
					normalToWorld = ufbx_matrix_for_normals(&toWorld);
					isFirst = false;
				}
				clusterBones.push_back(cluster->bone_node == nullptr ? 0 : getBone(cluster->bone_node, cluster->bind_to_world));
			}
		}
		bool isMirrored = ufbx_matrix_determinant(&toWorld) < 0;

		std::vector<const ufbx_blend_channel *> channels = getChannels(mesh);
		std::vector<Json> primitives;
		std::vector<uint32_t> corners(mesh->max_face_triangles * 3);

		for (const ufbx_mesh_part &part : mesh->material_parts)
		{
			if (part.num_triangles == 0)
				continue;
			const ufbx_material *material = part.index < mesh->materials.count ? mesh->materials.data[part.index] : nullptr;
			bool hasTexture = material != nullptr && textureOf(material->pbr.base_color, material->fbx.diffuse_color) != nullptr;
			// Vertex colors are often other data when there is a texture
			bool hasColor = mesh->vertex_color.exists && !hasTexture;

			std::vector<Vertex> vertices;
			vertices.reserve(part.num_triangles * 3);
			for (uint32_t faceIndex : part.face_indices)
			{
				uint32_t triangles = ufbx_triangulate_face(corners.data(), corners.size(), mesh, mesh->faces.data[faceIndex]);
				for (uint32_t i = 0; i < triangles * 3; ++i)
				{
					uint32_t corner = corners[isMirrored ? i - i % 3 + 2 - i % 3 : i];
					Vertex v;
					memset(&v, 0, sizeof(v));
					ufbx_vec3 position = ufbx_transform_position(&toWorld, ufbx_get_vertex_vec3(&mesh->vertex_position, corner));
					ufbx_vec3 normal = mesh->vertex_normal.exists ? ufbx_transform_direction(&normalToWorld, ufbx_get_vertex_vec3(&mesh->vertex_normal, corner)) : ufbx_vec3{0, 1, 0};
					double length = sqrt(normal.x * normal.x + normal.y * normal.y + normal.z * normal.z);
					if (length <= 0)
						length = 1;
					for (int k = 0; k < 3; ++k)
					{
						v.position[k] = (float)position.v[k];
						v.normal[k] = (float)(normal.v[k] / length);
					}
					if (mesh->vertex_uv.exists)
					{
						ufbx_vec2 uv = ufbx_get_vertex_vec2(&mesh->vertex_uv, corner);
						v.uv[0] = (float)uv.x;
						v.uv[1] = 1 - (float)uv.y;
					}
					if (hasColor)
					{
						ufbx_vec4 color = ufbx_get_vertex_vec4(&mesh->vertex_color, corner);
						for (int k = 0; k < 4; ++k)
							v.color[k] = (float)color.v[k];
					}
					v.source = mesh->vertex_indices.data[corner];
					if (skin != nullptr)
						setWeights(v, skin, clusterBones);
					vertices.push_back(v);
				}
			}

			std::vector<uint32_t> indices(vertices.size());
			ufbx_vertex_stream stream = {vertices.data(), vertices.size(), sizeof(Vertex)};
			ufbx_error error;
			size_t count = ufbx_generate_indices(&stream, 1, indices.data(), indices.size(), nullptr, &error);
			if (count == 0)
				continue;
			vertices.resize(count);

			std::vector<float> positions, normals, uvs, colors, weights;
			std::vector<uint16_t> boneIndices;
			float low[3] = {INFINITY, INFINITY, INFINITY}, high[3] = {-INFINITY, -INFINITY, -INFINITY};
			for (const Vertex &v : vertices)
			{
				positions.insert(positions.end(), v.position, v.position + 3);
				normals.insert(normals.end(), v.normal, v.normal + 3);
				uvs.insert(uvs.end(), v.uv, v.uv + 2);
				if (hasColor)
					colors.insert(colors.end(), v.color, v.color + 4);
				if (skin != nullptr)
				{
					weights.insert(weights.end(), v.weights, v.weights + 4);
					boneIndices.insert(boneIndices.end(), v.joints, v.joints + 4);
				}
				for (int k = 0; k < 3; ++k)
				{
					low[k] = std::min(low[k], v.position[k]);
					high[k] = std::max(high[k], v.position[k]);
				}
			}

			Json json = "{\"attributes\":{\"POSITION\":" + std::to_string(addFloats(positions, 3, ",\"min\":" + numbers({low[0], low[1], low[2]}) + ",\"max\":" + numbers({high[0], high[1], high[2]})));
			json += ",\"NORMAL\":" + std::to_string(addFloats(normals, 3));
			json += ",\"TEXCOORD_0\":" + std::to_string(addFloats(uvs, 2));
			if (hasColor)
				json += ",\"COLOR_0\":" + std::to_string(addFloats(colors, 4));
			if (skin != nullptr)
			{
				json += ",\"WEIGHTS_0\":" + std::to_string(addFloats(weights, 4));
				json += ",\"JOINTS_0\":" + std::to_string(addAccessor(boneIndices.data(), boneIndices.size() * 2, count, 5123, "VEC4"));
			}
			json += "},\"indices\":" + std::to_string(addAccessor(indices.data(), indices.size() * 4, indices.size(), 5125, "SCALAR"));
			if (material != nullptr)
				json += ",\"material\":" + std::to_string(material->typed_id);
			if (!channels.empty())
			{
				std::vector<Json> targets;
				for (const ufbx_blend_channel *channel : channels)
					targets.push_back(addShape(channel->target_shape, mesh, vertices, toWorld, normalToWorld));
				json += ",\"targets\":" + array(targets);
			}
			primitives.push_back(json + "}");
		}
		if (primitives.empty())
			return meshIndices[mesh] = -1;

		Json json = "{\"primitives\":" + array(primitives);
		if (!channels.empty())
		{
			std::vector<Json> shapeNames, weights;
			for (const ufbx_blend_channel *channel : channels)
			{
				shapeNames.push_back(quote(toString(channel->name.length > 0 ? channel->name : channel->target_shape->name)));
				weights.push_back(number(channel->weight));
			}
			json += ",\"weights\":" + array(weights) + ",\"extras\":{\"targetNames\":" + array(shapeNames) + "}";
		}
		meshes.push_back(json + "}");
		return meshIndices[mesh] = (int)meshes.size() - 1;
	}

	static void setWeights(Vertex &v, const ufbx_skin_deformer *skin, const std::vector<int> &clusterBones)
	{
		// They come sorted, from the biggest to the smallest
		ufbx_skin_vertex source = skin->vertices.data[v.source];
		double total = 0;
		uint32_t count = std::min(source.num_weights, 4u);
		for (uint32_t i = 0; i < count; ++i)
			total += skin->weights.data[source.weight_begin + i].weight;
		if (total <= 0)
		{
			v.joints[0] = (uint16_t)clusterBones[0];
			v.weights[0] = 1;
			return;
		}
		for (uint32_t i = 0; i < count; ++i)
		{
			ufbx_skin_weight weight = skin->weights.data[source.weight_begin + i];
			v.joints[i] = (uint16_t)clusterBones[weight.cluster_index];
			v.weights[i] = (float)(weight.weight / total);
		}
	}

	Json addShape(const ufbx_blend_shape *shape, const ufbx_mesh *mesh, const std::vector<Vertex> &vertices, const ufbx_matrix &toWorld, const ufbx_matrix &normalToWorld)
	{
		std::vector<int> offsets(mesh->num_vertices, -1);
		for (size_t i = 0; i < shape->num_offsets; ++i)
			if (shape->offset_vertices.data[i] < offsets.size())
				offsets[shape->offset_vertices.data[i]] = (int)i;
		bool hasNormals = shape->normal_offsets.count == shape->num_offsets && shape->num_offsets > 0;
		std::vector<float> positions, normals;
		for (const Vertex &v : vertices)
		{
			int offset = offsets[v.source];
			ufbx_vec3 position = {0, 0, 0}, normal = {0, 0, 0};
			if (offset >= 0)
			{
				position = ufbx_transform_direction(&toWorld, shape->position_offsets.data[offset]);
				if (hasNormals)
					normal = ufbx_transform_direction(&normalToWorld, shape->normal_offsets.data[offset]);
			}
			for (int k = 0; k < 3; ++k)
			{
				positions.push_back((float)position.v[k]);
				normals.push_back((float)normal.v[k]);
			}
		}
		Json json = "{\"POSITION\":" + std::to_string(addFloats(positions, 3));
		if (hasNormals)
			json += ",\"NORMAL\":" + std::to_string(addFloats(normals, 3));
		return json + "}";
	}

	// ------------- Nodes -------------

	static Json transform(const ufbx_transform &t)
	{
		return ",\"translation\":" + numbers({t.translation.x, t.translation.y, t.translation.z}) + ",\"rotation\":" + numbers({t.rotation.x, t.rotation.y, t.rotation.z, t.rotation.w}) + ",\"scale\":" + numbers({t.scale.x, t.scale.y, t.scale.z});
	}

	int addLight(const ufbx_light *light)
	{
		if (light->type != UFBX_LIGHT_POINT && light->type != UFBX_LIGHT_DIRECTIONAL && light->type != UFBX_LIGHT_SPOT)
			return -1;
		Json json = "{\"color\":" + numbers({light->color.x, light->color.y, light->color.z}) + ",\"intensity\":" + number(light->intensity);
		if (light->type == UFBX_LIGHT_SPOT)
			json += ",\"type\":\"spot\",\"spot\":{\"innerConeAngle\":" + number(light->inner_angle / 2 * 3.14159265 / 180) + ",\"outerConeAngle\":" + number(light->outer_angle / 2 * 3.14159265 / 180) + "}";
		else
			json += light->type == UFBX_LIGHT_POINT ? ",\"type\":\"point\"" : ",\"type\":\"directional\"";
		lights.push_back(json + "}");
		return (int)lights.size() - 1;
	}

	int addNode(const ufbx_node *node, std::set<const ufbx_node *> &boneNodes)
	{
		int mesh = node->mesh != nullptr ? addMesh(node->mesh) : -1;
		bool isSkinnedMesh = mesh >= 0 && isSkinned(node->mesh);
		std::string name = unique(toString(node->name), "Node");

		if (isSkinnedMesh)
		{
			// They're moved only by the bones
			nodes.push_back("{\"name\":" + quote(name) + ",\"mesh\":" + std::to_string(mesh) + ",\"skin\":0}");
			meshNodeIndices[node] = (int)nodes.size() - 1;
			sceneNodes.push_back(std::to_string(nodes.size() - 1));
			if (node->children.count == 0 && boneNodes.count(node) == 0)
				return -1;
			name = unique(name, "Node");
		}

		int index = (int)nodes.size();
		nodes.push_back("");
		nodeIndices[node] = index;
		std::vector<Json> children;
		for (const ufbx_node *child : node->children)
		{
			int childIndex = addNode(child, boneNodes);
			if (childIndex >= 0)
				children.push_back(std::to_string(childIndex));
		}
		int light = node->light != nullptr ? addLight(node->light) : -1;
		if (light >= 0)
		{
			// They point to -Z in glTF
			ufbx_vec3 to = node->light->local_direction;
			double w = 1 - to.z;
			ufbx_quat q = w < 1e-6 ? ufbx_quat{0, 1, 0, 0} : ufbx_quat{to.y, -to.x, 0, w};
			double length = sqrt(q.x * q.x + q.y * q.y + q.z * q.z + q.w * q.w);
			nodes.push_back("{\"name\":" + quote(unique(name, "Light")) + ",\"rotation\":" + numbers({q.x / length, q.y / length, q.z / length, q.w / length}) + ",\"extensions\":{\"KHR_lights_punctual\":{\"light\":" + std::to_string(light) + "}}}");
			children.push_back(std::to_string(nodes.size() - 1));
		}

		Json json = "{\"name\":" + quote(name) + transform(node->local_transform);
		if (mesh >= 0 && !isSkinnedMesh)
		{
			json += ",\"mesh\":" + std::to_string(mesh);
			meshNodeIndices[node] = index;
		}
		if (!children.empty())
			json += ",\"children\":" + array(children);
		nodes[index] = json + "}";
		return index;
	}

	void addSkin(const std::set<const ufbx_node *> &boneNodes)
	{
		if (bones.empty())
			return;
		std::vector<float> inverses;
		std::vector<Json> joints;
		auto add = [&](const ufbx_node *node, const ufbx_matrix &bind) {
			ufbx_matrix inverse = ufbx_matrix_invert(&bind);
			joints.push_back(std::to_string(nodeIndices[node]));
			for (int c = 0; c < 4; ++c)
			{
				for (int r = 0; r < 3; ++r)
					inverses.push_back((float)inverse.cols[c].v[r]);
				inverses.push_back(c == 3 ? 1.0f : 0.0f);
			}
		};
		std::set<const ufbx_node *> added;
		for (auto &bone : bones)
		{
			add(bone.first, bone.second);
			added.insert(bone.first);
		}
		for (const ufbx_node *node : boneNodes) // Their parents also move them
			if (added.count(node) == 0)
				add(node, node->node_to_world);
		skin = "{\"joints\":" + array(joints) + ",\"inverseBindMatrices\":" + std::to_string(addAccessor(inverses.data(), inverses.size() * 4, joints.size(), 5126, "MAT4")) + "}";
	}

	// ------------- Animations -------------

	static double evaluate(const ufbx_baked_vec3_list &keys, double time)
	{
		if (keys.count == 0)
			return 0;
		size_t i = 0;
		while (i + 1 < keys.count && keys.data[i + 1].time <= time)
			++i;
		if (i + 1 == keys.count || time <= keys.data[i].time)
			return keys.data[i].value.x;
		double amount = (time - keys.data[i].time) / (keys.data[i + 1].time - keys.data[i].time);
		return keys.data[i].value.x + (keys.data[i + 1].value.x - keys.data[i].value.x) * amount;
	}

	void addAnimation(const ufbx_anim_stack *stack)
	{
		ufbx_bake_opts opts = {};
		opts.trim_start_time = true;
		opts.key_reduction_enabled = true;
		ufbx_error error;
		std::unique_ptr<ufbx_baked_anim, void (*)(ufbx_baked_anim *)> baked(ufbx_bake_anim(scene, stack->anim, &opts, &error), ufbx_free_baked_anim);
		if (baked == nullptr)
			return;

		std::vector<Json> channels, samplers;
		auto add = [&](int node, const char *path, const std::vector<float> &times, const std::vector<float> &values, int components) {
			samplers.push_back("{\"input\":" + std::to_string(addTimes(times)) + ",\"output\":" + std::to_string(addFloats(values, components)) + "}");
			channels.push_back("{\"sampler\":" + std::to_string(samplers.size() - 1) + ",\"target\":{\"node\":" + std::to_string(node) + ",\"path\":\"" + path + "\"}}");
		};
		auto addVectors = [&](int node, const char *path, const ufbx_baked_vec3_list &keys) {
			std::vector<float> times, values;
			for (const ufbx_baked_vec3 &key : keys)
			{
				times.push_back((float)key.time);
				for (int k = 0; k < 3; ++k)
					values.push_back((float)key.value.v[k]);
			}
			if (!times.empty())
				add(node, path, times, values, 3);
		};
		for (const ufbx_baked_node &node : baked->nodes)
		{
			auto found = nodeIndices.find(scene->nodes.data[node.typed_id]);
			if (found == nodeIndices.end())
				continue;
			addVectors(found->second, "translation", node.translation_keys);
			std::vector<float> times, values;
			for (const ufbx_baked_quat &key : node.rotation_keys)
			{
				times.push_back((float)key.time);
				for (int k = 0; k < 4; ++k)
					values.push_back((float)key.value.v[k]);
			}
			if (!times.empty())
				add(found->second, "rotation", times, values, 4);
			addVectors(found->second, "scale", node.scale_keys);
		}

		std::map<uint32_t, const ufbx_baked_vec3_list *> percents;
		for (const ufbx_baked_element &element : baked->elements)
			for (const ufbx_baked_prop &prop : element.props)
				if (toString(prop.name) == UFBX_DeformPercent)
					percents[element.element_id] = &prop.keys;
		for (auto &meshNode : meshNodeIndices)
		{
			std::vector<const ufbx_blend_channel *> shapes = getChannels(meshNode.first->mesh);
			std::set<float> times;
			for (const ufbx_blend_channel *shape : shapes)
			{
				auto keys = percents.find(shape->element_id);
				if (keys != percents.end())
					for (const ufbx_baked_vec3 &key : *keys->second)
						times.insert((float)key.time);
			}
			if (times.empty())
				continue;
			std::vector<float> values;
			for (float time : times)
				for (const ufbx_blend_channel *shape : shapes)
				{
					auto keys = percents.find(shape->element_id);
					values.push_back((float)(keys == percents.end() ? shape->weight : evaluate(*keys->second, time) / 100));
				}
			add(meshNode.second, "weights", std::vector<float>(times.begin(), times.end()), values, 1);
		}
		if (!channels.empty())
			animations.push_back("{\"name\":" + quote(unique(toString(stack->name), "Animation")) + ",\"channels\":" + array(channels) + ",\"samplers\":" + array(samplers) + "}");
	}

	std::string convert()
	{
		for (const ufbx_material *material : scene->materials)
			addMaterial(material);
		names.clear(); // Only nodes need to be different from each other

		std::set<const ufbx_node *> boneNodes;
		for (const ufbx_mesh *mesh : scene->meshes)
			if (mesh->instances.count > 0 && isSkinned(mesh))
				for (const ufbx_skin_cluster *cluster : mesh->skin_deformers.data[0]->clusters)
					for (const ufbx_node *node = cluster->bone_node; node != nullptr && !node->is_root; node = node->parent)
						boneNodes.insert(node);

		for (const ufbx_node *node : scene->root_node->children)
		{
			int index = addNode(node, boneNodes);
			if (index >= 0)
				sceneNodes.push_back(std::to_string(index));
		}
		addSkin(boneNodes);
		names.clear();
		for (const ufbx_anim_stack *stack : scene->anim_stacks)
			addAnimation(stack);

		Json json = "{\"asset\":{\"version\":\"2.0\",\"generator\":\"foxlite\"},\"scene\":0,\"scenes\":[{\"nodes\":" + array(sceneNodes) + "}]";
		auto add = [&](const char *name, const std::vector<Json> &items) {
			if (!items.empty())
				json += Json(",\"") + name + "\":" + array(items);
		};
		json += ",\"nodes\":" + array(nodes);
		add("meshes", meshes);
		add("materials", materials);
		add("textures", textures);
		add("images", images);
		add("accessors", accessors);
		add("bufferViews", views);
		add("animations", animations);
		if (!skin.empty())
			json += ",\"skins\":[" + skin + "]";
		if (!lights.empty())
			json += ",\"extensions\":{\"KHR_lights_punctual\":{\"lights\":" + array(lights) + "}}";
		json += ",\"samplers\":[";
		for (int i = 0; i < 4; ++i)
			json += Json(i ? "," : "") + "{\"magFilter\":9729,\"minFilter\":9987,\"wrapS\":" + (i & 1 ? "33071" : "10497") + ",\"wrapT\":" + (i & 2 ? "33071" : "10497") + "}";
		json += "],\"buffers\":[{\"byteLength\":" + std::to_string(binary.size()) + "}]}";

		while (json.size() % 4)
			json += ' ';
		while (binary.size() % 4)
			binary += '\0';
		std::string file;
		auto write = [&](uint32_t v) { file.append((const char *)&v, 4); };
		file += "glTF";
		write(2);
		write((uint32_t)(28 + json.size() + binary.size()));
		write((uint32_t)json.size());
		file += "JSON";
		file += json;
		write((uint32_t)binary.size());
		file.append("BIN\0", 4);
		return file + binary;
	}
};

int foxfbx_convert(const unsigned char *data, int size)
{
	output.clear();
	lastError.clear();

	ufbx_load_opts opts = {};
	opts.target_axes = ufbx_axes_right_handed_y_up;
	opts.target_unit_meters = 1;
	opts.space_conversion = UFBX_SPACE_CONVERSION_MODIFY_GEOMETRY;
	opts.geometry_transform_handling = UFBX_GEOMETRY_TRANSFORM_HANDLING_MODIFY_GEOMETRY;
	opts.inherit_mode_handling = UFBX_INHERIT_MODE_HANDLING_COMPENSATE;
	opts.generate_missing_normals = true;
	opts.clean_skin_weights = true;

	ufbx_error error;
	std::unique_ptr<ufbx_scene, void (*)(ufbx_scene *)> scene(ufbx_load_memory(data, size, &opts, &error), ufbx_free_scene);
	if (scene == nullptr)
	{
		lastError = toString(error.description);
		return 0;
	}
	Converter converter;
	converter.scene = scene.get();
	output = converter.convert();
	if (output.size() > INT_MAX)
	{
		output.clear();
		lastError = "It's too big";
	}
	return (int)output.size();
}

void foxfbx_read(unsigned char *result)
{
	memcpy(result, output.data(), output.size());
	output.clear();
	output.shrink_to_fit();
}

const char *foxfbx_getError()
{
	return lastError.c_str();
}
