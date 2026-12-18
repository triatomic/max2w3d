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
		L"dropEmptyPasses", L"dropPasses", L"variantSuffix",
	};

	// Export options, given as keywords (name:value) or as a Dictionary entry of wwExportW3DList.
	struct Option
	{
		std::wstring Key; // a copy, so it can't be collected while the options are read
		Value* Data;
	};

	using Options = std::vector<Option>;

	// A misspelled option would otherwise be ignored without a word. "file" is only known in list entries.
	void CheckKeys(const Options& options, bool entry)
	{
		for (const Option& option : options)
		{
			const wchar_t* key = option.Key.c_str();
			bool found = entry && !_wcsicmp(key, L"file");

			for (const wchar_t* known : ExportKeys)
			{
				found = found || !_wcsicmp(key, known);
			}

			if (!found)
			{
				throw RuntimeError(L"Unknown export option: ", Name::intern(key));
			}
		}
	}

	Options GetKeywordOptions(Value** arg_list, int count, int positional)
	{
		Options options;

		for (int i = positional + 1; i + 1 < count; i += 2)
		{
			options.push_back({ arg_list[i]->to_string(), arg_list[i + 1] });
		}

		CheckKeys(options, false);
		return options;
	}

	// The values stay held by the Dictionary.
	Options GetDictionaryOptions(MXSDictionaryValue* dict)
	{
		Options options;
		one_typed_value_local(Array* keys);
		vl.keys = dict->getKeys();

		for (int i = 0; i < vl.keys->size; i++)
		{
			options.push_back({ vl.keys->data[i]->to_string(), dict->get(vl.keys->data[i]) });
		}

		CheckKeys(options, true);
		return options;
	}

	// Null if the option was not given.
	Value* GetKey(const Options& options, const wchar_t* key)
	{
		for (const Option& option : options)
		{
			if (!_wcsicmp(option.Key.c_str(), key))
			{
				return option.Data;
			}
		}

		return nullptr;
	}

	// Null if the keyword was not given.
	Value* GetKey(Value** arg_list, int count, const wchar_t* key)
	{
		Value* value = _get_key_arg(arg_list, count, Name::intern(key));
		return value == &unsupplied ? nullptr : value;
	}

	std::wstring GetText(Value* value, const wchar_t* what)
	{
		if (!is_string(value) && !is_name(value))
		{
			throw TypeError(what, value, class_tag(String));
		}

		return value->to_string();
	}

	void ReadBool(const Options& options, const wchar_t* key, bool& result)
	{
		if (Value* value = GetKey(options, key))
		{
			result = value->to_bool() != FALSE;
		}
	}

	// A node or an array of nodes.
	void ReadNodes(Value* value, const wchar_t* what, std::unordered_set<INode*>& nodes)
	{
		if (is_array(value))
		{
			Array* array = (Array*)value;

			for (int i = 0; i < array->size; i++)
			{
				if (!is_node(array->data[i]))
				{
					throw TypeError(what, array->data[i], class_tag(MAXNode));
				}

				nodes.insert(array->data[i]->to_node());
			}
		}
		else if (is_node(value))
		{
			nodes.insert(value->to_node());
		}
		else
		{
			throw TypeError(what, value, class_tag(Array));
		}
	}

	void AddNodes(Value* value, W3DExportRequest& request)
	{
		request.UseNodeFilter = true;
		ReadNodes(value, L"nodes: needs a node or an array of nodes (for a collection use \"as array\")", request.Nodes);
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
			request.LayerNodes.insert(node);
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

	// Adds the swaps in front of the ones already in the request, since the first match wins.
	void AddTextureSwaps(Value* value, W3DExportRequest& request)
	{
		const wchar_t* what = L"textureSwaps: needs an array of #(\"old.tga\", \"new.tga\" [, objects [, minUp]])";

		if (!is_array(value))
		{
			throw TypeError(what, value, class_tag(Array));
		}

		Array* swaps = (Array*)value;
		std::vector<W3DTextureSwap> result;

		for (int i = 0; i < swaps->size; i++)
		{
			Value* rule = swaps->data[i];

			if (!is_array(rule) || ((Array*)rule)->size < 2 || ((Array*)rule)->size > 4)
			{
				throw TypeError(what, rule, class_tag(Array));
			}

			Array* parts = (Array*)rule;
			W3DTextureSwap swap;
			swap.From = CStr::FromMCHAR(GetText(parts->data[0], what).c_str());
			swap.To = CStr::FromMCHAR(GetText(parts->data[1], what).c_str());

			if (parts->size > 2 && parts->data[2] != &undefined)
			{
				swap.AllNodes = false;
				ReadNodes(parts->data[2], L"textureSwaps: the objects must be a node, an array of nodes or undefined", swap.Nodes);
			}

			if (parts->size > 3 && parts->data[3] != &undefined)
			{
				swap.HasMinUp = true;
				swap.MinUp = parts->data[3]->to_float();
			}

			result.push_back(swap);
		}

		result.insert(result.end(), request.TextureSwaps.begin(), request.TextureSwaps.end());
		request.TextureSwaps = std::move(result);
	}

	// dropPasses:#(1, #(1, objects), ...)
	void AddDropPasses(Value* value, W3DExportRequest& request)
	{
		const wchar_t* what = L"dropPasses: needs a pass number or an array of pass numbers and #(pass, objects)";
		const auto readpass = [what](Value* pass)
		{
			if (!is_number(pass) || pass->to_int() < 0 || pass->to_int() > 3)
			{
				throw RuntimeError(L"dropPasses: the pass must be 0 to 3, got: ", pass);
			}

			return pass->to_int();
		};

		if (!is_array(value))
		{
			request.DropPasses.push_back({ readpass(value) });
			return;
		}

		Array* items = (Array*)value;

		for (int i = 0; i < items->size; i++)
		{
			Value* item = items->data[i];
			W3DPassDrop drop;

			if (is_array(item))
			{
				if (((Array*)item)->size != 2)
				{
					throw TypeError(what, item, class_tag(Array));
				}

				drop.Pass = readpass(((Array*)item)->data[0]);

				if (((Array*)item)->data[1] != &undefined)
				{
					drop.AllNodes = false;
					ReadNodes(((Array*)item)->data[1], L"dropPasses: the objects must be a node, an array of nodes or undefined", drop.Nodes);
				}
			}
			else
			{
				drop.Pass = readpass(item);
			}

			request.DropPasses.push_back(drop);
		}
	}

	void SetVariantSuffixes(Value* value, W3DExportRequest& request)
	{
		const wchar_t* what = L"variantSuffix: needs a suffix such as \"_D\" or an array of them";
		request.VariantSuffixes.clear();

		if (value == &undefined)
		{
			return;
		}

		const auto add = [&](Value* suffix)
		{
			const std::wstring text = GetText(suffix, what);

			if (text.empty())
			{
				throw RuntimeError(L"variantSuffix: a suffix can't be empty");
			}

			request.VariantSuffixes.push_back(CStr::FromMCHAR(text.c_str()).data());
		};

		if (!is_array(value))
		{
			add(value);
			return;
		}

		Array* suffixes = (Array*)value;

		for (int i = 0; i < suffixes->size; i++)
		{
			add(suffixes->data[i]);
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

	// Applies the options to the request. In a list entry they replace the list's options, except textureSwaps: and
	// dropPasses:, which are added to them, the entry's swaps first.
	void ReadRequest(const Options& options, W3DExportRequest& request, bool entry)
	{
		if (Value* value = GetKey(options, L"type"))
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

		if (Value* value = GetKey(options, L"startFrame"))
		{
			request.Settings.AnimFramesStart = value->to_int();
		}

		if (Value* value = GetKey(options, L"endFrame"))
		{
			request.Settings.AnimFramesEnd = value->to_int();
		}

		if (Value* value = GetKey(options, L"skeleton"))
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
		ReadBool(options, L"selectedOnly", selectedonly);
		Value* nodes = GetKey(options, L"nodes");
		Value* layers = GetKey(options, L"layers");

		if (selectedonly && (nodes || layers))
		{
			throw RuntimeError(L"selectedOnly: can't be used with nodes: or layers:");
		}

		// An entry that chooses objects replaces the list's choice.
		if (entry && (selectedonly || nodes || layers))
		{
			request.UseNodeFilter = false;
			request.Nodes.clear();
			request.LayerNodes.clear();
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

		if (Value* value = GetKey(options, L"origin"))
		{
			if (value == &undefined)
			{
				request.HasOrigin = false;
			}
			else
			{
				SetOrigin(value, request);
			}
		}

		if (Value* value = GetKey(options, L"textureSwaps"))
		{
			AddTextureSwaps(value, request);
		}

		if (Value* value = GetKey(options, L"dropPasses"))
		{
			AddDropPasses(value, request);
		}

		if (Value* value = GetKey(options, L"variantSuffix"))
		{
			SetVariantSuffixes(value, request);
		}

		ReadBool(options, L"includeHidden", request.IncludeHidden);
		ReadBool(options, L"smoothNormals", request.Settings.SmoothVertexNormals);
		ReadBool(options, L"optimizeCollision", request.Settings.OptimiseCollisions);
		ReadBool(options, L"deduplicate", request.Settings.MeshDeduplication);
		ReadBool(options, L"newAABTree", request.Settings.NewAABTree);
		ReadBool(options, L"mikkTSpace", request.Settings.MikkTSpace);
		ReadBool(options, L"dropEmptyPasses", request.Settings.DropEmptyPasses);
	}

	W3DExportRequest ReadRequest(Value** arg_list, int count, int positional)
	{
		W3DExportRequest request;
		request.Settings = GetSavedExportSettings();
		ReadRequest(GetKeywordOptions(arg_list, count, positional), request, false);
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

// wwExportW3DList #(entry, ...) [options]  ->  array of Dictionaries
// An entry is #(file, layers [, textureSwaps [, origin]]) or a Dictionary with #file and any export options.
def_visible_primitive(wwExportW3DList, "wwExportW3DList");
Value* wwExportW3DList_cf(Value** arg_list, int count)
{
	check_arg_count_with_keys(wwExportW3DList, 1, count);
	const wchar_t* what = L"Needs an array of entries: #(file, layers, textureSwaps, origin), the last two optional, or a Dictionary with #file and export options";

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
		if (is_dictionary(list->data[i]))
		{
			const Options options = GetDictionaryOptions((MXSDictionaryValue*)list->data[i]);
			Value* file = GetKey(options, L"file");

			if (!file)
			{
				throw RuntimeError(L"A list entry has no #file: ", list->data[i]);
			}

			W3DExportRequest request = common;
			ReadRequest(options, request, true);
			files.push_back(ReadFileName(file));
			requests.push_back(std::move(request));
			continue;
		}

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
			AddTextureSwaps(entry->data[2], request);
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
