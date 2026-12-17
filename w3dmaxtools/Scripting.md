# Scripting max2w3d

## Exporting from a script

```maxscript
r = wwExportW3D "C:\\out\\tank.w3d" type:#hierarchicalModel layers:"Tank" origin:$TankRoot
if not r[#success] do print r[#errors]
```

No window is shown. Options you leave out use the settings saved in the scene by the export dialog, or the
defaults. The scene itself is not changed. A misspelled option is an error.

| Option | Value |
| --- | --- |
| `type:` | `#hierarchicalModel`, `#hierarchicalAnimatedModel`, `#pureAnimation`, `#skeleton`, `#terrain`, `#simpleMesh` |
| `startFrame:` `endFrame:` | Frames to export, for the animated types |
| `skeleton:` | Path of an existing skeleton `.w3d`, or `undefined` to export one |
| `selectedOnly:` | `true` to export the selection |
| `nodes:` | A node or an array of nodes |
| `layers:` | A layer name or an array of names. Sub-layers are included |
| `includeHidden:` | `true` to export hidden objects too |
| `origin:` | A node, point3 or matrix3 to use as the model's 0,0,0. Nothing has to be moved. Not for models with several "Origin" nodes |
| `textureSwaps:` | `#(#("house.tga", "house_snow.tga"), ...)` |
| `dropEmptyPasses:` | `true` to leave out material passes without a texture |
| `smoothNormals:` `optimizeCollision:` `deduplicate:` `newAABTree:` `mikkTSpace:` | `true` / `false`, as in the dialog |

Use only one of `selectedOnly:`, `nodes:` and `layers:`.

If there is any error, no file is written and an existing file stays as it was.

The result is a Dictionary: `#success`, `#file`, `#errors`, `#warnings`, `#meshes` (each with `#name`,
`#triangles`, `#vertices`, `#passes`), `#triangles`, `#vertices` and `#log`. `wwGetLastExport()` returns the same
for the last export, however it was started.

3ds Max's own `exportFile "a.w3d" #noPrompt selectedOnly:true using:W3DExport` also works.

### Several models from one scene

```maxscript
-- #(file, layers, texture swaps, origin); the last two are optional, undefined skips one
wwExportW3DList #(
    #("C:\\out\\house.w3d",   "House"),
    #("C:\\out\\house_d.w3d", "House", #(#("house.tga", "house_d.tga"))),
    #("C:\\out\\tower.w3d",   #("Tower", "Flags"), undefined, $TowerRoot)
) type:#hierarchicalModel
```

Options after the list apply to every entry. The result is an array of Dictionaries.

## Materials

Passes are numbered from 0, texture stages are 0 and 1.

```maxscript
wwSetBlendMode mtl 0 #alphaBlend      -- also sets source, destination, z-write and alpha test
wwSetMapType mtl 0 0 #environment
```

`wwSetBlendMode`, `wwSetSrcBlend`, `wwSetDestBlend`, `wwSetPriGradient`, `wwSetDepthCompare`, `wwSetDetailColor`,
`wwSetDetailAlpha`, `wwSetMapType`, `wwSetAnimType` and `wwSetPassHint` take the name shown in the material editor
or the number. A wrong name lists the valid ones. `wwGetBlendMode` and `wwGetMapType` return names.

The properties (`mtl.blendmode = 5`) only take numbers. Setting `blendmode` now also sets the exported values.

## Vertex alpha

```maxscript
wwSetVertexAlpha $Glass 0.25 verts:#{1..40}   -- 0.0 invisible, 1.0 solid; all vertices without verts:
```

Works on an Editable Mesh or Editable Poly and can't be undone. The alpha only shows on a pass that uses alpha
blend or alpha test; the export warns when no pass does. The value is kept in vertex data channel 11. Without
that channel, 3ds Max's own vertex alpha is exported.
