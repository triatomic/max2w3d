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
| `layers:` | A layer name or an array of names. Sub-layers are included, and so are layers that are switched off |
| `includeHidden:` | `true` to export hidden objects too. Without it, objects hidden one by one stay out, even on a layer named in `layers:` |
| `origin:` | A node, point3 or matrix3 to use as the model's 0,0,0. Nothing has to be moved. Not for models with several "Origin" nodes. `undefined` turns it off |
| `textureSwaps:` | `#(#("house.tga", "house_snow.tga"), ...)`. A rule can also name objects and `minUp`, see below |
| `dropPasses:` | Material passes to leave out, numbered from 0: `1`, `#(1, 2)`, or `#(#(1, $Glow))` for some objects only. A rule that drops nothing gives a warning |
| `variantSuffix:` | A string or an array, such as `#("_D", "_N")`. See below |
| `dropEmptyPasses:` | `true` to leave out material passes without a texture |
| `smoothNormals:` `optimizeCollision:` `deduplicate:` `newAABTree:` `mikkTSpace:` | `true` / `false`, as in the dialog |

`selectedOnly:` can't be combined with `nodes:` or `layers:`. `nodes:` and `layers:` together export both.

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

An entry can also be a Dictionary with `#file` and any of the options above. Its options replace the shared ones,
except `textureSwaps` and `dropPasses`, which are added, the entry's own first. If an entry names objects (`#nodes`,
`#layers` or `#selectedOnly`), the shared ones are not used for it.

```maxscript
wwExportW3DList #(
    Dictionary #(#file, "C:\\out\\tank.w3d") #(#type, #hierarchicalAnimatedModel) #(#startFrame, 0) #(#endFrame, 60),
    Dictionary #(#file, "C:\\out\\tank_d.w3d") #(#type, #hierarchicalModel) #(#skeleton, "C:\\out\\tank.w3d") \
        #(#layers, #("Tank", "Tank Damaged")) #(#variantSuffix, "_D") #(#dropPasses, #(#(1, $Glow))),
    Dictionary #(#file, "C:\\out\\tank_a1.w3d") #(#type, #pureAnimation) #(#skeleton, "C:\\out\\tank.w3d") \
        #(#startFrame, 70) #(#endFrame, 130)
) layers:"Tank" origin:$TankRoot
```

### Variants

With `variantSuffix:"_D"`, an object named `Turret_D` is written as `TURRET` and takes the place of `Turret`. It
moves with `Turret`'s bone, so a variant file can use the skeleton of the base file. A `_D` object without a partner,
such as `Rubble_D`, is written as `RUBBLE` on its parent's bone. Case is ignored. Two variants that would get the same
name are an error.

### Texture swaps

A rule is `#(from, to)`, `#(from, to, objects)` or `#(from, to, objects, minUp)`. `objects` is a node, an array of
nodes, or `undefined` for all. With `minUp`, only faces that face up at least that much are swapped: the `z` of the
face's flat normal in model space, from -1 (down) to 1 (up), at the frame the time slider is on.

A face is swapped once, by the first rule that fits its texture name in the scene; a `to` name is never swapped
again. `from` ignores case, and `to` is written exactly as given. A rule that swaps nothing gives a warning, also when
no face faces up as much as its `minUp`.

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
