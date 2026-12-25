#pragma once

#include <BulletSoftBody/btSoftBody.h>
#include <algorithm>
#include <array>
#include <map>
#include <memory>
#include <set>
#include <utility>
#include <vector>

// A mesh as a soft body of Bullet, vertices in the same place are only one of its nodes
struct FoxSoftMesh
{
	std::unique_ptr<btSoftBody> body;
	std::vector<int> nodes; // Of each vertex
	std::vector<std::array<int, 3>> faces;
	std::vector<std::vector<int>> facesOf; // The ones around each vertex, only of its side
	std::vector<btVector3> places;

	void build(btSoftBodyWorldInfo &info, const btVector3 *vertices, int numVertices, const int *indices, int numIndices, bool onlyLines)
	{
		std::vector<btVector3> unique;
		std::map<std::array<float, 3>, int> added;
		for (int i = 0; i < numVertices; ++i)
		{
			const btVector3 &p = vertices[i];
			auto place = added.emplace(std::array<float, 3>{(float)p.x(), (float)p.y(), (float)p.z()}, (int)unique.size());
			if (place.second)
				unique.push_back(p);
			nodes.push_back(place.first->second);
		}

		body.reset(new btSoftBody(&info, (int)unique.size(), unique.data(), nullptr));
		std::set<std::pair<int, int>> links;
		std::set<std::array<int, 3>> addedFaces;
		std::vector<std::vector<int>> facesOfNodes(unique.size());
		facesOf.resize(numVertices);
		for (int i = 0; i + 2 < numIndices; i += 3)
		{
			std::array<int, 3> face;
			for (int k = 0; k < 3; ++k)
				face[k] = nodes[indices[i + k]];
			for (int k = 0; k < 3; ++k)
			{
				int a = std::min(face[k], face[(k + 1) % 3]), b = std::max(face[k], face[(k + 1) % 3]);
				if (a != b && links.emplace(a, b).second)
					body->appendLink(a, b);
			}
			if (face[0] == face[1] || face[1] == face[2] || face[2] == face[0])
				continue;
			for (int k = 0; k < 3; ++k)
			{
				facesOfNodes[face[k]].push_back((int)faces.size());
				facesOf[indices[i + k]].push_back((int)faces.size());
			}
			faces.push_back(face);
			// Clothes can have the same ones for their back
			std::sort(face.begin(), face.end());
			if (!onlyLines && addedFaces.insert(face).second)
				body->appendFace(faces.back()[0], faces.back()[1], faces.back()[2]);
		}
		places = unique;
		for (int i = 0; i < numVertices; ++i)
		{
			btVector3 normal(0, 0, 0);
			for (int face : facesOf[i])
				normal += getNormal(face);
			facesOf[i].clear();
			for (int face : facesOfNodes[nodes[i]])
				if (getNormal(face).dot(normal) > 0)
					facesOf[i].push_back(face);
		}
	}

	btVector3 getNormal(int face) const
	{
		const btVector3 &a = places[faces[face][0]];
		return (places[faces[face][1]] - a).cross(places[faces[face][2]] - a);
	}

	// getPlace: where to write each node
	template <class Function>
	void write(Function getPlace, float *positions, float *normals)
	{
		for (int i = 0; i < (int)places.size(); ++i)
			places[i] = getPlace(i);
		for (size_t i = 0; i < nodes.size(); ++i)
		{
			btVector3 normal(0, 0, 0);
			for (int face : facesOf[i])
				normal += getNormal(face);
			normal = normal.length2() > 1e-24f ? normal.normalized() : btVector3(0, 1, 0);
			for (int k = 0; k < 3; ++k)
			{
				positions[i * 3 + k] = places[nodes[i]][k];
				normals[i * 3 + k] = normal[k];
			}
		}
	}
};
