// MAXScript functions that export without the dialog. See Scripting.md.
#include <triobj.h>
#include <polyobj.h>
#include <modstack.h>
#include <ilayer.h>
#include <ilayermanager.h>
#include <maxscript\maxscript.h>
#include <maxscript\maxwrapper\mxsobjects.h>
#include <maxscript\foundation\numbers.h>
#include <maxscript\foundation\strings.h>
#include <maxscript\foundation\name.h>
#include <maxscript\foundation\arrays.h>
#include <maxscript\foundation\3dmath.h>
#include <maxscript\foundation\MXSDictionaryValue.h>
#include <maxscript\macros\define_instantiation_functions.h>
#include "w3dexportrequest.h"

using namespace W3D::MaxTools;

namespace
{
	struct ExportTypeName
	{
		const wchar_t* Name;
		W3DExportType Type;
	};

	const ExportTypeName ExportTypeNames[] = {
		{ L"hierarchicalModel", W3DExportType::HierarchicalModel },
		{ L"hierarchicalAnimatedModel", W3DExportType::HierarchicalAnimatedModel },
		{ L"pureAnimation", W3DExportType::PureAnimation },
		{ L"skeleton", W3DExportType::Skeleton },
		{ L"terrain", W3DExportType::Terrain },
		{ L"simpleMesh", W3DExportType::SimpleMesh },
	};

	const wchar_t* const ExportKeys[] = {
		L"type", L"startFrame", L"endFrame", L"skeleton", L"selectedOnly", L"nodes", L"layers", L"includeHidden",
		L"origin", L"textureSwaps", L"smoothNormals", L"optimizeCollision", L"deduplicate", L"newAABTree", L"mikkTSpace",
		L"dropEmptyPasses",
	};

	// Null if the keyword was not given.
	Value* GetKey(Value** arg_list, int count, const wchar_t* key)
	{
		Value* value = _get_key_arg(arg_list, count, Name::intern(key));
		return value == &unsupplied ? nullptr : value;
	}

	// A misspelled keyword would otherwise be ignored without a word.
	void CheckKeys(Value** arg_list, int count, int positional)
	{
		for (int i = positional + 1; i < count; i += 2)
		{
			const wchar_t* key = arg_list[i]->to_string();
			bool found = false;

			for (const wchar_t* known : ExportKeys)
			{
				found = found || !_wcsicmp(key, known);
			}

			if (!found)
			{
				throw RuntimeError(L"Unknown export option: ", arg_list[i]);
			}
		}
	}

	std::wstring GetText(Value* value, const wchar_t* what)
	{
		if (!is_string(value) && !is_name(value))
		{
			throw TypeError(what, value, class_tag(String));
		}

		return value->to_string();
	}

	void ReadBool(Value** arg_list, int count, const wchar_t* key, bool& result)
	{
		if (Value* value = GetKey(arg_list, count, key))
		{
			result = value->to_bool() != FALSE;
		}
	}

	void AddNodes(Value* value, W3DExportRequest& request)
	{
		request.UseNodeFilter = true;

		if (is_array(value))
		{
			Array* array = (Array*)value;

			for (int i = 0; i < array->size; i++)
			{
				request.Nodes.insert(array->data[i]->to_node());
			}
		}
		else if (is_node(value))
		{
			request.Nodes.insert(value->to_node());
		}
		else
		{
			throw TypeError(L"nodes: needs a node or an array of nodes (for a collection use \"as array\")", value, class_tag(Array));
		}
	}

	bool IsInLayer(INode* node, const std::vector<ILayer*>& layers)
	{
		for (ILayer* layer = (ILayer*)node->GetReference(NODE_LAYER_REF); layer; layer = layer->GetParentLayer())
		{
			if (std::find(layers.begin(), layers.end(), layer) != layers.end())
			{
				return true;
			}
		}

		return false;
	}

	void AddLayerNodes(INode* node, const std::vector<ILayer*>& layers, W3DExportRequest& request)
	{
		if (!node->IsRootNode() && IsInLayer(node, layers))
		{
			request.Nodes.insert(node);
		}

		for (int i = 0; i < node->NumberOfChildren(); i++)
		{
			AddLayerNodes(node->GetChildNode(i), layers, request);
		}
	}

	ILayer* FindLayer(Value* value)
	{
		const std::wstring name = GetText(value, L"layers: needs a layer name or an array of layer names");
		ILayer* layer = GetCOREInterface13()->GetLayerManager()->GetLayer(MSTR(name.c_str()));

		if (!layer)
		{
			throw RuntimeError(L"There is no layer named: ", value);
		}

		return layer;
	}

	void AddLayers(Value* value, W3DExportRequest& request)
	{
		std::vector<ILayer*> layers;

		if (is_array(value))
		{
			Array* array = (Array*)value;

			for (int i = 0; i < array->size; i++)
			{
				layers.push_back(FindLayer(array->data[i]));
			}
		}
		else
		{
			layers.push_back(FindLayer(value));
		}

		request.UseNodeFilter = true;
		AddLayerNodes(GetCOREInterface()->GetRootNode(), layers, request);
	}

	void AddTextureSwaps(Value* value, W3DExportRequest& request)
	{
		const wchar_t* what = L"textureSwaps: needs an array of #(\"old.tga\", \"new.tga\") pairs";

		if (!is_array(value))
		{
			throw TypeError(what, value, class_tag(Array));
		}

		Array* swaps = (Array*)value;

		for (int i = 0; i < swaps->size; i++)
		{
			Value* pair = swaps->data[i];

			if (!is_array(pair) || ((Array*)pair)->size != 2)
			{
				throw TypeError(what, pair, class_tag(Array));
			}

			W3DTextureSwap swap;
			swap.From = CStr::FromMCHAR(GetText(((Array*)pair)->data[0], what).c_str());
			swap.To = CStr::FromMCHAR(GetText(((Array*)pair)->data[1], what).c_str());
			request.TextureSwaps.push_back(swap);
		}
	}

	void SetOrigin(Value* value, W3DExportRequest& request)
	{
		request.HasOrigin = true;

		if (is_node(value))
		{
			request.Origin = value->to_node()->GetNodeTM(GetCOREInterface()->GetTime());
		}
		else if (is_point3(value))
		{
			request.Origin = TransMatrix(value->to_point3());
		}
		else if (is_matrix3(value))
		{
			request.Origin = value->to_matrix3();
		}
		else
		{
			throw TypeError(L"origin: needs a node, a point3 or a matrix3", value, class_tag(MAXNode));
		}
	}

	W3DExportRequest ReadRequest(Value** arg_list, int count, int positional)
	{
		CheckKeys(arg_list, count, positional);
		W3DExportRequest request;
		request.Settings = GetSavedExportSettings();

		if (Value* value = GetKey(arg_list, count, L"type"))
		{
			const std::wstring name = GetText(value, L"type: needs a name such as #hierarchicalModel");
			bool found = false;

			for (const ExportTypeName& type : ExportTypeNames)
			{
				if (!_wcsicmp(name.c_str(), type.Name))
				{
					request.Settings.ExportType = type.Type;
					found = true;
				}
			}

			if (!found)
			{
				throw RuntimeError(L"type: must be #hierarchicalModel, #hierarchicalAnimatedModel, #pureAnimation, #skeleton, #terrain or #simpleMesh, got: ", value);
			}
		}

		if (Value* value = GetKey(arg_list, count, L"startFrame"))
		{
			request.Settings.AnimFramesStart = value->to_int();
		}

		if (Value* value = GetKey(arg_list, count, L"endFrame"))
		{
			request.Settings.AnimFramesEnd = value->to_int();
		}

		if (Value* value = GetKey(arg_list, count, L"skeleton"))
		{
			request.Settings.UseExistingSkeleton = value != &undefined;

			if (request.Settings.UseExistingSkeleton)
			{
				const std::wstring path = GetText(value, L"skeleton: needs the path of a .w3d file");

				if (path.size() >= MAX_PATH)
				{
					throw RuntimeError(L"skeleton: the path is too long: ", value);
				}

				wcscpy_s(request.Settings.ExistingSkeletonFileName, path.c_str());
			}
		}

		bool selectedonly = false;
		ReadBool(arg_list, count, L"selectedOnly", selectedonly);
		Value* nodes = GetKey(arg_list, count, L"nodes");
		Value* layers = GetKey(arg_list, count, L"layers");

		if ((selectedonly ? 1 : 0) + (nodes ? 1 : 0) + (layers ? 1 : 0) > 1)
		{
			throw RuntimeError(L"Use only one of selectedOnly:, nodes: and layers:");
		}

		if (selectedonly)
		{
			request.UseNodeFilter = true;
			Interface* ip = GetCOREInterface();

			for (int i = 0; i < ip->GetSelNodeCount(); i++)
			{
				request.Nodes.insert(ip->GetSelNode(i));
			}
		}

		if (nodes)
		{
			AddNodes(nodes, request);
		}

		if (layers)
		{
			AddLayers(layers, request);
		}

		if (Value* value = GetKey(arg_list, count, L"origin"))
		{
			SetOrigin(value, request);
		}

		if (Value* value = GetKey(arg_list, count, L"textureSwaps"))
		{
			AddTextureSwaps(value, request);
		}

		ReadBool(arg_list, count, L"includeHidden", request.IncludeHidden);
		ReadBool(arg_list, count, L"smoothNormals", request.Settings.SmoothVertexNormals);
		ReadBool(arg_list, count, L"optimizeCollision", request.Settings.OptimiseCollisions);
		ReadBool(arg_list, count, L"deduplicate", request.Settings.MeshDeduplication);
		ReadBool(arg_list, count, L"newAABTree", request.Settings.NewAABTree);
		ReadBool(arg_list, count, L"mikkTSpace", request.Settings.MikkTSpace);
		ReadBool(arg_list, count, L"dropEmptyPasses", request.Settings.DropEmptyPasses);
		return request;
	}

	std::wstring ReadFileName(Value* value)
	{
		std::wstring file = GetText(value, L"The file name must be a string");
		const size_t dot = file.find_last_of(L'.');

		if (dot == std::wstring::npos || _wcsicmp(file.c_str() + dot, L".w3d"))
		{
			file += L".w3d";
		}

		return file;
	}

	// New values are stored in their container at once, so the garbage collector can't take them.
	void PutText(MXSDictionaryValue* dict, const wchar_t* key, const wchar_t* text)
	{
		dict->put(Name::intern(key), new String(text));
	}

	void PutTexts(MXSDictionaryValue* dict, const wchar_t* key, const std::vector<std::wstring>& texts)
	{
		Array* array = new Array((int)texts.size());
		dict->put(Name::intern(key), array);

		for (const std::wstring& text : texts)
		{
			array->append(new String(text.c_str()));
		}
	}

	void FillResult(MXSDictionaryValue* dict, const W3DExportReport& report)
	{
		int triangles = 0;
		int vertices = 0;
		dict->put(Name::intern(L"success"), report.Success ? (Value*)&true_value : (Value*)&false_value);
		PutText(dict, L"file", report.File.c_str());
		PutTexts(dict, L"errors", report.Errors);
		PutTexts(dict, L"warnings", report.Warnings);
		Array* meshes = new Array((int)report.Meshes.size());
		dict->put(Name::intern(L"meshes"), meshes);

		for (const W3DExportMeshStats& stats : report.Meshes)
		{
			MXSDictionaryValue* mesh = new MXSDictionaryValue();
			meshes->append(mesh);
			PutText(mesh, L"name", stats.Name.c_str());
			mesh->put(Name::intern(L"triangles"), Integer::intern(stats.Triangles));
			mesh->put(Name::intern(L"vertices"), Integer::intern(stats.Vertices));
			mesh->put(Name::intern(L"passes"), Integer::intern(stats.Passes));
			triangles += stats.Triangles;
			vertices += stats.Vertices;
		}

		dict->put(Name::intern(L"triangles"), Integer::intern(triangles));
		dict->put(Name::intern(L"vertices"), Integer::intern(vertices));
		PutText(dict, L"log", report.Log.c_str());
	}

	// The mesh at the bottom of the modifier stack, where vertex data can be stored.
	Object* GetBaseObject(INode* node)
	{
		Object* object = node->GetObjectRef();

		while (object && object->SuperClassID() == GEN_DERIVOB_CLASS_ID)
		{
			object = ((IDerivedObject*)object)->GetObjRef();
		}

		return object;
	}

	constexpr int AlphaChannel = 10; // "vertex data channel 11" in 3ds Max

	template<typename T>
	void SetAlpha(T& mesh, int vertexcount, const BitArray* chosen, float alpha)
	{
		if (!mesh.vDataSupport(AlphaChannel))
		{
			mesh.setVDataSupport(AlphaChannel, TRUE);
			float* data = mesh.vertexFloat(AlphaChannel);

			for (int i = 0; i < vertexcount; i++)
			{
				data[i] = 100.0f;
			}
		}

		float* data = mesh.vertexFloat(AlphaChannel);

		for (int i = 0; i < vertexcount; i++)
		{
			if (!chosen || (*chosen)[i])
			{
				data[i] = alpha * 100.0f;
			}
		}
	}
}

// wwExportW3D <file> [options]  ->  Dictionary describing the result
def_visible_primitive(wwExportW3D, "wwExportW3D");
Value* wwExportW3D_cf(Value** arg_list, int count)
{
	check_arg_count_with_keys(wwExportW3D, 1, count);
	const std::wstring file = ReadFileName(arg_list[0]);
	W3DExportRequest request = ReadRequest(arg_list, count, 1);
	RunW3DExport(file.c_str(), request);
	one_typed_value_local(MXSDictionaryValue* result);
	vl.result = new MXSDictionaryValue();
	FillResult(vl.result, GetLastExportReport());
	return_value(vl.result);
}

// wwExportW3DList #(#(file, layers [, textureSwaps [, origin]]), ...) [options]  ->  array of Dictionaries
def_visible_primitive(wwExportW3DList, "wwExportW3DList");
Value* wwExportW3DList_cf(Value** arg_list, int count)
{
	check_arg_count_with_keys(wwExportW3DList, 1, count);
	const wchar_t* what = L"Needs an array of #(file, layers, textureSwaps, origin); the last two are optional";

	if (!is_array(arg_list[0]))
	{
		throw TypeError(what, arg_list[0], class_tag(Array));
	}

	const W3DExportRequest common = ReadRequest(arg_list, count, 1);
	Array* list = (Array*)arg_list[0];
	std::vector<std::wstring> files;
	std::vector<W3DExportRequest> requests;

	// Read the whole list first so a mistake in the last entry shows before anything is exported.
	for (int i = 0; i < list->size; i++)
	{
		if (!is_array(list->data[i]))
		{
			throw TypeError(what, list->data[i], class_tag(Array));
		}

		Array* entry = (Array*)list->data[i];

		if (entry->size < 2 || entry->size > 4)
		{
			throw TypeError(what, entry, class_tag(Array));
		}

		W3DExportRequest request = common;

		if (entry->data[1] != &undefined)
		{
			if (common.UseNodeFilter)
			{
				throw RuntimeError(L"The list already names layers, so selectedOnly:, nodes: and layers: can't be used with it");
			}

			AddLayers(entry->data[1], request);
		}

		if (entry->size > 2 && entry->data[2] != &undefined)
		{
			// The first match wins, so the entry's own swaps go before the shared ones.
			request.TextureSwaps.clear();
			AddTextureSwaps(entry->data[2], request);
			request.TextureSwaps.insert(request.TextureSwaps.end(), common.TextureSwaps.begin(), common.TextureSwaps.end());
		}

		if (entry->size > 3 && entry->data[3] != &undefined)
		{
			SetOrigin(entry->data[3], request);
		}

		files.push_back(ReadFileName(entry->data[0]));
		requests.push_back(std::move(request));
	}

	one_typed_value_local(Array* result);
	vl.result = new Array((int)files.size());

	for (size_t i = 0; i < files.size(); i++)
	{
		RunW3DExport(files[i].c_str(), requests[i]);
		MXSDictionaryValue* dict = new MXSDictionaryValue();
		vl.result->append(dict);
		FillResult(dict, GetLastExportReport());
	}

	return_value(vl.result);
}

// wwGetLastExport()  ->  the same Dictionary for the last export, however it was started
def_visible_primitive(wwGetLastExport, "wwGetLastExport");
Value* wwGetLastExport_cf(Value** arg_list, int count)
{
	check_arg_count(wwGetLastExport, 0, count);
	one_typed_value_local(MXSDictionaryValue* result);
	vl.result = new MXSDictionaryValue();
	FillResult(vl.result, GetLastExportReport());
	return_value(vl.result);
}

// wwSetVertexAlpha <node> <alpha 0-1> [verts:<bitarray|array>]
def_visible_primitive(wwSetVertexAlpha, "wwSetVertexAlpha");
Value* wwSetVertexAlpha_cf(Value** arg_list, int count)
{
	check_arg_count_with_keys(wwSetVertexAlpha, 2, count);

	if (!is_node(arg_list[0]))
	{
		throw TypeError(L"Max INode", arg_list[0], class_tag(MAXNode));
	}

	INode* node = arg_list[0]->to_node();
	const float alpha = arg_list[1]->to_float();

	if (!(alpha >= 0.0f && alpha <= 1.0f))
	{
		throw RuntimeError(L"The alpha must be from 0.0 (invisible) to 1.0 (solid), got: ", arg_list[1]);
	}

	Object* object = GetBaseObject(node);
	const bool istri = object && object->IsSubClassOf(triObjectClassID);
	const bool ispoly = object && !istri && object->IsSubClassOf(polyObjectClassID);

	if (!istri && !ispoly)
	{
		throw RuntimeError(L"Vertex alpha can only be set on an Editable Mesh or Editable Poly: ", arg_list[0]);
	}

	const int vertexcount = istri ? ((TriObject*)object)->GetMesh().numVerts : ((PolyObject*)object)->GetMesh().numv;
	BitArray chosen(vertexcount);
	Value* verts = GetKey(arg_list, count, L"verts");

	if (verts)
	{
		const auto choose = [&](int vertex)
		{
			if (vertex < 1 || vertex > vertexcount)
			{
				throw RuntimeError(L"verts: there is no vertex with the number ", Integer::intern(vertex));
			}

			chosen.Set(vertex - 1);
		};

		if (is_bitarray(verts))
		{
			const BitArray& bits = verts->to_bitarray();

			for (int i = 0; i < bits.GetSize(); i++)
			{
				if (bits[i])
				{
					choose(i + 1);
				}
			}
		}
		else if (is_array(verts))
		{
			Array* array = (Array*)verts;

			for (int i = 0; i < array->size; i++)
			{
				choose(array->data[i]->to_int());
			}
		}
		else
		{
			throw TypeError(L"verts: needs a bitarray or an array of vertex numbers", verts, class_tag(BitArrayValue));
		}
	}

	if (istri)
	{
		SetAlpha(((TriObject*)object)->GetMesh(), vertexcount, verts ? &chosen : nullptr, alpha);
	}
	else
	{
		SetAlpha(((PolyObject*)object)->GetMesh(), vertexcount, verts ? &chosen : nullptr, alpha);
	}

	object->NotifyDependents(FOREVER, PART_ALL, REFMSG_CHANGE);
	return &ok;
}
