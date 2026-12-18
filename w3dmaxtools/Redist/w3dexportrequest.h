#pragma once
#ifndef W3D_MAX_TOOLS_INCLUDE_W3D_EXPORT_REQUEST_H
#define W3D_MAX_TOOLS_INCLUDE_W3D_EXPORT_REQUEST_H

// Settings and results of an export. Apart from w3dexport.h because the MAXScript SDK
// headers define their own StringClass and can't be used together with engine_string.h.
#include <max.h>
#include <string>
#include <unordered_set>
#include <vector>

namespace W3D::MaxTools
{
	enum class W3DExportType : uint8
	{
		HierarchicalModel = 0,
		HierarchicalAnimatedModel,
		PureAnimation,
		Skeleton,
		Terrain,
		SimpleMesh,

		Num
	};


	struct W3DExportSettings
	{
		W3DExportType ExportType = W3DExportType::HierarchicalModel;
		bool ExportSkeleton = true;
		bool UseExistingSkeleton = false;
		bool ExportAnimation = true;
		bool ExportGeometry = true;
		MCHAR ExistingSkeletonFileDirectory[MAX_PATH] = {};
		MCHAR ExistingSkeletonFileName[MAX_PATH] = {};
		int AnimFramesStart = 0u;
		int AnimFramesEnd = 100u;
		bool SmoothVertexNormals = true;
		bool ReviewLog = false;
		bool OptimiseCollisions = true;
		bool ExportAsTerrain = false;
#ifndef W3X
		bool MeshDeduplication = false;
		bool NewAABTree = false;
#else
		bool NonDefaultCompressionSettings = false;
		int CompressionTypes = 3;
		float MaxTranslationError = 0.002f;
		float MaxRotationError = 0.003f;
		float MaxVisibilityError = 0.01f;
		bool ForceKeyReduction = false;
		int KeyReduction = 50;
		float MaxAdaptiveDeltaError = 0.001f;
#endif
		bool MikkTSpace = false;
#ifndef W3X
		// No longer read. v1.9.0.04 stored "false" here in every scene it touched, so
		// the option now lives in DropEmptyPasses, where "false" keeps all passes.
		bool RenegadePassHack = false;
		// When true, material passes without a texture are left out of the file.
		// Add new fields at the end only: scenes store this struct as raw bytes and
		// older, shorter layouts must remain a clean prefix.
		bool DropEmptyPasses = false;
#endif
	};

#ifndef W3X
	// A shorter saved layout is recognised by its size, so the first new field must
	// start at or after the end of the v1.9.0.04 struct (1064 bytes).
	static_assert(offsetof(W3DExportSettings, DropEmptyPasses) >= 1064, "DropEmptyPasses must start past the v1.9.0.04 layout");
#endif

	// What the last export did. Filled in by every export, with or without the dialog.
	struct W3DExportMeshStats
	{
		std::wstring Name;
		int Triangles;
		int Vertices;
		int Passes;
	};

	struct W3DExportReport
	{
		bool Success = false;
		std::wstring File;
		std::vector<std::wstring> Errors;
		std::vector<std::wstring> Warnings;
		std::vector<W3DExportMeshStats> Meshes;
		std::wstring Log;
	};

	struct W3DTextureSwap
	{
		std::string From;
		std::string To;
		bool AllNodes = true; // otherwise only on the objects in Nodes
		std::unordered_set<INode*> Nodes;
		bool HasMinUp = false; // otherwise only on faces whose normal Z is at least MinUp
		float MinUp = 0.0f;
		bool Used = false;
	};

	// A material pass left out of the file.
	struct W3DPassDrop
	{
		int Pass = 0; // from 0
		bool AllNodes = true; // otherwise only on the objects in Nodes
		std::unordered_set<INode*> Nodes;
		bool Used = false;
	};

	// One export started from a script.
	struct W3DExportRequest
	{
		W3DExportSettings Settings;
		bool UseNodeFilter = false; // export only the nodes in Nodes
		std::unordered_set<INode*> Nodes;
		// Chosen through layers:. They are exported even when their layer is switched off.
		std::unordered_set<INode*> LayerNodes;
		bool IncludeHidden = false;
		bool HasOrigin = false; // treat Origin as the model's 0,0,0
		Matrix3 Origin;
		std::vector<W3DTextureSwap> TextureSwaps;
		std::vector<W3DPassDrop> DropPasses;
		// "SBHULL_D" with suffix "_D" is written as "SBHULL", and the object "SBHULL" is left out.
		std::vector<std::string> VariantSuffixes;
	};

	// Settings saved in the scene by the export dialog, or the defaults. Never modifies the scene.
	W3DExportSettings GetSavedExportSettings();
	// Exports without any window. Returns true if there were no errors; see GetLastExportReport().
	bool RunW3DExport(const MCHAR* file, W3DExportRequest& request);
	const W3DExportReport& GetLastExportReport();
}

#endif //W3D_MAX_TOOLS_INCLUDE_W3D_EXPORT_REQUEST_H
