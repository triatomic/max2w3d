-- Run with run-tests.ps1. Exports small scenes and writes PASS or FAIL for each check to result.txt.
(
	global tOut = (systemTools.getEnvVariable "W3D_TEST_OUT") + "\\"
	global tLog = createFile (tOut + "result.txt")
	fn lg s = (format "%\n" s to:tLog; flush tLog)
	fn check name cond = lg ((if cond then "PASS " else "FAIL ") + name)
	fn show name r = (
		lg ("== " + name + " success=" + r[#success] as string + " tris=" + r[#triangles] as string + " verts=" + r[#vertices] as string)
		for e in r[#errors] do lg ("   E " + e)
		for e in r[#warnings] do lg ("   W " + e)
		for m in r[#meshes] do lg ("   M " + m[#name] + " " + m[#triangles] as string + "/" + m[#vertices] as string + "/" + m[#passes] as string)
	)
	fn same a b = (
		local f1 = fopen a "rb", f2 = fopen b "rb", ok = true
		while ok do (
			local x = readByte f1, y = readByte f2
			if x != y do ok = false
			if x == undefined do exit
		)
		fclose f1; fclose f2; ok
	)
	fn mkTex n = (bitmaptexture filename:("C:\\tex\\" + n))
	fn mkMat n t passes:1 = (
		local m = W3DMaterial name:n passcount:passes
		if t != undefined do (m.stage0texenabled = true; m.stage0texturemap = mkTex t)
		m
	)
	fn asMesh o = (convertToMesh o; o)

	-- A few things read back from a .w3d file, for checks the export result can't show.
	global w3dMesh = 0, w3dPass = 0
	fn w3dStr f n = (
		local s = "", done = false
		for i = 1 to n do (local b = readByte f #unsigned; if b == 0 then done = true else if not done do s += bit.intAsChar b)
		s
	)
	-- Every chunk as #(id, data position, size, mesh number, pass number).
	fn w3dWalk f e out = (
		while ftell f + 8 <= e do (
			-- the top bit marks a chunk that holds chunks; readLong returns it as a negative number
			local id = readLong f #signed, sz = readLong f #signed
			local sub = sz < 0
			if sub do sz = bit.and sz 0x7FFFFFFF
			local p = ftell f
			if id == 0 do (w3dMesh += 1; w3dPass = 0)
			if id == 0x38 do w3dPass += 1
			append out #(id, p, sz, w3dMesh, w3dPass)
			if sub do w3dWalk f (p + sz) out
			fseek f (p + sz) #seek_set
		)
		out
	)
	fn w3dRead file = (
		w3dMesh = 0; w3dPass = 0
		local f = fopen file "rb"
		local out = w3dWalk f (getFileSize file) #()
		fclose f
		out
	)
	-- Mesh number, by name.
	fn w3dFindMesh file name = (
		local f = fopen file "rb", found = 0
		for c in w3dRead file where c[1] == 0x1F do (fseek f (c[2] + 8) #seek_set; if w3dStr f 16 == name do found = c[4])
		fclose f
		found
	)
	-- The texture of each face in one pass (pass 1 is the first), or one name if all faces share it.
	fn w3dFaceTextures file name pass = (
		local chunks = w3dRead file, m = w3dFindMesh file name, f = fopen file "rb", names = #(), ids = #()
		for c in chunks where c[4] == m and c[1] == 0x32 do (fseek f c[2] #seek_set; append names (w3dStr f c[3]))
		for c in chunks where c[4] == m and c[5] == pass and c[1] == 0x49 do (fseek f c[2] #seek_set; for i = 1 to c[3] / 4 do append ids (readLong f #signed))
		fclose f
		for i in ids collect (if i >= 0 then names[i + 1] else undefined)
	)
	fn w3dTextureNames file name = (
		local chunks = w3dRead file, m = w3dFindMesh file name, f = fopen file "rb"
		local names = for c in chunks where c[4] == m and c[1] == 0x32 collect (fseek f c[2] #seek_set; w3dStr f c[3])
		fclose f
		names
	)
	fn w3dMeshMin file name = (
		local m = w3dFindMesh file name, f = fopen file "rb", p
		for c in w3dRead file where c[4] == m and c[1] == 0x1F do (fseek f (c[2] + 76) #seek_set; p =[readFloat f, readFloat f, readFloat f])
		fclose f
		p
	)
	-- Bone number of each HLOD sub-object, by mesh name.
	fn w3dHlodBones file = (
		local d = Dictionary #string, f = fopen file "rb"
		for c in w3dRead file where c[1] == 0x704 do (
			fseek f c[2] #seek_set
			local bone = readLong f
			local n = filterString (w3dStr f 32) "."
			d[n[n.count]] = bone
		)
		fclose f
		d
	)
	-- Visibility bit channels as #(pivot, first frame, last frame, default, bits).
	fn w3dVisChannels file = (
		local f = fopen file "rb"
		local out = for c in w3dRead file where c[1] == 0x203 collect (
			fseek f c[2] #seek_set
			local f0 = readShort f #unsigned, f1 = readShort f #unsigned, fl = readShort f #unsigned, pv = readShort f #unsigned, df = readByte f #unsigned
			local bits = "", byte = 0
			for i = 0 to f1 - f0 do (
				if mod i 8 == 0 do byte = readByte f #unsigned
				bits += (if bit.get byte (mod i 8 + 1) then "1" else "0")
			)
			#(pv, f0, f1, df, bits)
		)
		fclose f
		out
	)
	fn w3dAnimHeader file = (
		local f = fopen file "rb", h
		for c in w3dRead file where c[1] == 0x201 do (fseek f (c[2] + 4) #seek_set; h = #(w3dStr f 16, w3dStr f 16, readLong f, readLong f))
		fclose f
		h
	)
	fn w3dPivots file = (
		local f = fopen file "rb", names = #()
		for c in w3dRead file where c[1] == 0x102 do for i = 0 to c[3] / 60 - 1 do (fseek f (c[2] + i * 60) #seek_set; append names (w3dStr f 16))
		fclose f
		names
	)
	fn countOf arr v = ((for x in arr where x == v collect x).count)
	fn w3dCount file id = ((for c in w3dRead file where c[1] == id collect c).count)
	-- The text of the first chunk with this id.
	fn w3dText file id = (
		local f = fopen file "rb", s
		for c in w3dRead file where c[1] == id and s == undefined do (fseek f c[2] #seek_set; s = w3dStr f c[3])
		fclose f
		s
	)
	fn w3dFloats file id = (
		local f = fopen file "rb", out = #()
		for c in w3dRead file where c[1] == id do (fseek f c[2] #seek_set; for i = 1 to c[3] / 4 do append out (readFloat f))
		fclose f
		out
	)
	-- The lowest X of every mesh.
	fn w3dMeshMins file = (
		local f = fopen file "rb"
		local out = for c in w3dRead file where c[1] == 0x1F collect (fseek f (c[2] + 76) #seek_set; readFloat f)
		fclose f
		out
	)
	fn copyStart a b n = (
		local f = fopen a "rb", g = fopen b "wb"
		for i = 1 to n do writeByte g (readByte f #unsigned) #unsigned
		fclose f; fclose g
	)
	try (
		resetMaxFile #noPrompt
		local lA = LayerManager.newLayerFromName "ModelA"
		local lB = LayerManager.newLayerFromName "ModelB"
		local lC = LayerManager.newLayerFromName "ModelB_sub"
		lC.setParent lB
		local a1 = asMesh (teapot name:"Pot" segs:8 pos:[100,50,0] material:(mkMat "potmat" "house.tga"))
		local a2 = asMesh (box name:"Crate" pos:[200,0,0] material:(mkMat "cratemat" "crate.tga"))
		local b1 = asMesh (sphere name:"Ball" segs:40 pos:[-100,0,0] material:(mkMat "ballmat" undefined))
		local b2 = asMesh (box name:"ThisNameIsFarTooLongA" pos:[-200,0,0] material:(mkMat "longmat" "house.tga"))
		local b3 = asMesh (box name:"ThisNameIsFarTooLongB" pos:[-300,0,0] material:(mkMat "longmat" "house.tga"))
		lA.addNode a1; lA.addNode a2; lB.addNode b1; lC.addNode b2; lC.addNode b3
		-- geometry only for long names, so the clash is a warning and not a duplicate bone
		wwSetExportBoneFlag b2 false; wwSetExportBoneFlag b3 false

		-- 1, 4
		local r = wwExportW3D (tOut + "a1.w3d") type:#hierarchicalModel layers:"ModelA" includeHidden:false
		show "layer A" r
		check "layer A: two meshes" (r[#success] and r[#meshes].count == 2)
		local r2 = wwExportW3D (tOut + "a1_again.w3d") type:#hierarchicalModel layers:"ModelA"
		check "dictionary is returned" (classof r == Dictionary)
		check "file exists" (doesFileExist (tOut + "a1.w3d"))
		-- names differ only in the model name; compare same name in another folder
		makeDir (tOut + "x") all:true; makeDir (tOut + "y") all:true
		wwExportW3D (tOut + "x\\m.w3d") type:#hierarchicalModel
		wwExportW3D (tOut + "y\\m.w3d") type:#hierarchicalModel
		check "6 identical output" (same (tOut + "x\\m.w3d") (tOut + "y\\m.w3d"))
		show "all" (wwGetLastExport())
		local r3 = wwExportW3D (tOut + "b") type:#hierarchicalModel layers:#("ModelB")
		show "layer B with sublayer" r3
		check "2 sub-layer included" (r3[#meshes].count == 3)
		check "extension added" (doesFileExist (tOut + "b.w3d"))
		check "5 name warnings" ((for w in r3[#warnings] where matchPattern w pattern:"*was cut*" collect w).count == 2)
		check "5 clash warning" ((for w in r3[#warnings] where matchPattern w pattern:"*both become*" collect w).count == 1)
		check "8 untextured mesh has a pass" ((for m in r3[#meshes] where m[#name] == "BALL" collect m[#passes])[1] == 1)

		-- 2 selected only
		select a1
		r = wwExportW3D (tOut + "sel.w3d") type:#simpleMesh selectedOnly:true origin:a1
		show "selected" r
		check "2 selected only" (r[#success] and r[#meshes].count == 1 and r[#meshes][1][#name] == "SEL")
		local ok = exportFile (tOut + "std_sel.w3d") #noPrompt selectedOnly:true using:W3DExport
		lg ("exportFile selectedOnly -> " + ok as string)
		show "exportFile selectedOnly" (wwGetLastExport())
		check "2 exportFile selectedOnly" (ok == true and (wwGetLastExport())[#meshes].count == 1)
		clearSelection()
		r = wwExportW3D (tOut + "none.w3d") selectedOnly:true
		show "nothing selected" r
		check "empty selection is an error and writes nothing" (not r[#success] and r[#errors].count == 1 and not (doesFileExist (tOut + "none.w3d")))
		r = wwExportW3D (tOut + "origin.w3d") type:#hierarchicalModel nodes:#(a1) origin:a1
		show "origin" r

		-- hidden
		hide a2
		r = wwExportW3D (tOut + "hid.w3d") layers:"ModelA" type:#hierarchicalModel
		show "hidden left out" r
		r = wwExportW3D (tOut + "hid2.w3d") layers:"ModelA" type:#hierarchicalModel includeHidden:true
		check "includeHidden" (r[#meshes].count == 2)
		unhide a2

		-- 3, 12
		local rs = wwExportW3DList #(#(tOut + "L1.w3d", "ModelA"), #(tOut + "L2.w3d", #("ModelA"), #(#("house.tga","house_d.tga"), #("nope","x"))), #(tOut + "L3.w3d", "ModelB", undefined, [-100,0,0])) type:#hierarchicalModel
		for x in rs do show x[#file] x
		check "3 list" (rs.count == 3 and (for x in rs where x[#success] collect x).count == 3)
		check "12 unused swap warned" ((for w in rs[2][#warnings] where matchPattern w pattern:"*nope*" collect w).count == 1)

		-- errors in arguments
		for c in #("wwExportW3D \"a\" tpye:#skeleton", "wwExportW3D \"a\" type:#bogus", "wwExportW3D \"a\" layers:\"Missing\"", "wwExportW3D \"a\" selectedOnly:true layers:\"ModelA\"", "wwSetBlendMode (W3DMaterial()) 0 #alphaBlnd", "wwSetBlendMode (W3DMaterial()) 4 #alphaBlend", "wwExportW3D \"a\" textureSwaps:#(\"a\")") do (
			local threw = false
			try (execute c) catch (threw = true; lg ("   threw: " + getCurrentException()))
			check ("bad argument: " + c) threw
		)
		r = wwExportW3D "C:\\no_such_folder_q\\a.w3d" type:#hierarchicalModel
		show "bad folder" r
		check "bad folder is an error" (not r[#success] and r[#errors].count >= 1)

		-- 7
		check "7 one pass by default" ((W3DMaterial()).passcount == 1)
		-- 10
		local m = W3DMaterial()
		wwSetBlendMode m 0 #alphaBlend
		check "10 wwSetBlendMode" (m.blendmode == 5 and m.blendmodesrc == 2 and m.blendmodedest == 5 and m.customblendwritezbuffer == false)
		check "10 wwGetBlendMode" ((wwGetBlendMode m 0) == #alphaBlend)
		m.blendmode_p2 = 1
		check "10 blendmode property sets the exported values" (m.blendmodesrc_p2 == 1 and m.blendmodedest_p2 == 1)
		wwSetMapType m 0 0 #environment
		check "10 map type" (m.stage0mapping == 1 and (wwGetMapType m 0 0) == #environment)
		wwSetDestBlend m 0 "SrcColor"
		check "10 US spelling" (m.blendmodedest == 2)
		wwSetDestBlend m 0 3
		check "10 numbers still work" (m.blendmodedest == 3)
		local mc = copy m
		check "copied material keeps custom values" (mc.blendmodedest == 3 and mc.blendmode == 5)

		-- 5, 8, 9 passes
		delete objects
		local two = mkMat "TwoPass" "base.tga" passes:2
		local bx = asMesh (box name:"TwoP" material:two)
		r = wwExportW3D (tOut + "two.w3d") type:#hierarchicalModel
		show "untextured opaque second pass" r
		check "8 kept" (r[#meshes][1][#passes] == 2 and r[#warnings].count == 1)
		r = wwExportW3D (tOut + "two_drop.w3d") type:#hierarchicalModel dropEmptyPasses:true
		show "dropped" r
		check "5 dropped with a warning" (r[#meshes][1][#passes] == 1 and r[#warnings].count == 1)
		bx.material = mkMat "Bare" undefined
		r = wwExportW3D (tOut + "bare_drop.w3d") type:#hierarchicalModel dropEmptyPasses:true
		check "8 never zero passes" (r[#meshes][1][#passes] == 1)
		local mm = multimaterial numsubs:3
		mm.materialList[1] = mkMat "OnePass" "one.tga"
		mm.materialList[2] = two
		wwSetBlendMode two 1 #add
		mm.materialList[3] = undefined
		bx.material = mm
		for f = 1 to bx.numfaces do setFaceMatID bx f (if f <= 4 then 1 else if f <= 8 then 2 else 3)
		update bx
		r = wwExportW3D (tOut + "pad.w3d") type:#hierarchicalModel
		show "different pass counts" r
		check "9 padded" (r[#success] and r[#meshes][1][#passes] == 2 and r[#warnings].count == 3)

		-- 11 alpha
		bx.material = mkMat "Alpha" "a.tga"
		wwSetVertexAlpha bx 0.25 verts:#{1..4}
		r = wwExportW3D (tOut + "alpha_ignored.w3d") type:#hierarchicalModel
		show "alpha ignored" r
		check "11 warned when ignored" ((for w in r[#warnings] where matchPattern w pattern:"*vertex alpha*" collect w).count == 1)
		wwSetBlendMode bx.material 0 #alphaBlend
		r = wwExportW3D (tOut + "alpha.w3d") type:#hierarchicalModel
		show "alpha used" r
		check "11 no warning when used" (r[#warnings].count == 0)
		local ep = box name:"Poly" pos:[50,0,0] material:bx.material
		convertToPoly ep
		wwSetVertexAlpha ep 0.5
		r = wwExportW3D (tOut + "alpha_poly.w3d") type:#simpleMesh nodes:ep
		show "poly alpha" r
		local th = false
		try (wwSetVertexAlpha (box()) 0.5) catch (th = true; lg ("   threw: " + getCurrentException()))
		check "11 not editable" th

		-- animation range
		delete objects
		local an = asMesh (box name:"Mover" material:(mkMat "Alpha" "a.tga"))
		with animate on (at time 20 an.pos = [100,0,0])
		r = wwExportW3D (tOut + "anim.w3d") type:#hierarchicalAnimatedModel startFrame:5 endFrame:15
		show "anim" r
		check "1 frame range" r[#success]
		r = wwExportW3D (tOut + "anim_only.w3d") type:#pureAnimation startFrame:0 endFrame:20 skeleton:(tOut + "anim.w3d")
		show "anim existing skeleton" r
		r = wwExportW3D (tOut + "anim_bad.w3d") type:#pureAnimation skeleton:"C:\\nope.w3d"
		show "missing skeleton" r
		check "missing skeleton is an error" (not r[#success])
		-- duplicate bones
		asMesh (box name:"SameLongBoneName_1"); asMesh (box name:"SameLongBoneName_2")
		r = wwExportW3D (tOut + "dup.w3d") type:#hierarchicalModel
		show "duplicate bones" r
		check "4 duplicate bones as text" (not r[#success] and matchPattern r[#errors][1] pattern:"*SameLongBoneName_1*SameLongBoneName_2*")

		-- a failed export leaves the old file alone
		fn sizeOf f = (if doesFileExist f then getFileSize f else 0)
		delete objects
		local keep = tOut + "keep.w3d"
		local cr = asMesh (box name:"Crate" material:(mkMat "CrateMat" "house.tga"))
		wwExportW3D keep type:#hierarchicalModel
		local size = sizeOf keep
		local cr2 = asMesh (box name:"Crate" pos:[50,0,0])
		r = wwExportW3D keep type:#hierarchicalModel
		check "failed export keeps the old file" (not r[#success] and size > 0 and sizeOf keep == size)
		delete cr2
		r = wwExportW3D keep type:#hierarchicalModel skeleton:"C:\\nope.w3d"
		check "missing skeleton keeps the old file" (not r[#success] and sizeOf keep == size)
		check "no temporary file is left" (not (doesFileExist (keep + ".tmp")))
		setFileAttribute keep #readOnly true
		r = wwExportW3D keep type:#hierarchicalModel
		setFileAttribute keep #readOnly false
		check "read-only file is an error" (not r[#success] and sizeOf keep == size and not (doesFileExist (keep + ".tmp")))

		-- an entry's own texture swap beats the shared one
		local cl = LayerManager.newLayerFromName "CrateLayer"
		cl.addNode cr
		rs = wwExportW3DList #(#(tOut + "swap.w3d", "CrateLayer", #(#("house.tga", "house_d.tga")))) type:#hierarchicalModel textureSwaps:#(#("house.tga", "house_snow.tga"))
		check "entry swap wins" (rs[1][#success] and matchPattern rs[1][#log] pattern:"*replaced by house_d.tga*" and rs[1][#warnings].count == 0)

		-- each message is in the log once
		r = wwExportW3D (tOut + "log.w3d") type:#hierarchicalModel textureSwaps:#(#("nope.tga", "x.tga"))
		check "warning is logged once" ((filterString (substituteString r[#log] "WARNING:" "\x01") "\x01" splitEmptyTokens:true).count == 2)

		-- settings that don't exist
		for c in #("wwSetSrcBlend (W3DMaterial()) 0 99", "wwSetBlendMode (W3DMaterial()) 0 99", "wwSetMapType (W3DMaterial()) 0 0 -1") do (
			local threw = false
			try (execute c) catch (threw = true)
			check ("bad number: " + c) threw
		)

		-- levels of detail
		cr.parent = dummy name:"Origin.00"
		local low = asMesh (box name:"Low" pos:[100,0,0])
		low.parent = dummy name:"Origin.01" pos:[100,0,0]
		r = wwExportW3D (tOut + "lod.w3d") type:#hierarchicalModel
		check "levels of detail" (r[#success] and r[#meshes].count == 2)
		r = wwExportW3D (tOut + "lod_origin.w3d") type:#hierarchicalModel origin:[0,0,0]
		check "origin with levels of detail is an error" (not r[#success] and not (doesFileExist (tOut + "lod_origin.w3d")))

		-- a MAXScript copy keeps the W3D settings, with no message box
		local ng = asMesh (box name:"NoGeo" pos:[0,300,0])
		wwSetExportGeoFlag ng false
		local ng2 = copy ng
		r = wwExportW3D (tOut + "copyflag.w3d") type:#hierarchicalModel nodes:#(ng2)
		check "copy keeps the W3D settings" ((for m in r[#meshes] where matchPattern m[#name] pattern:"NOGEO*" collect m).count == 0)

		-- variants: Dictionary entries, a switched-off layer, variantSuffix, dropPasses and limited texture swaps
		fn exactly a b = (a.count == b.count and (for i = 1 to a.count where bit.charAsInt a[i] != bit.charAsInt b[i] collect i).count == 0)
		resetMaxFile #noPrompt
		local vb = LayerManager.newLayerFromName "VBase"
		local vd = LayerManager.newLayerFromName "VDamaged"
		local glowMat = mkMat "glow" "p.tga" passes:2
		glowMat.stage0texenabled_p2 = true
		glowMat.stage0texturemap_p2 = mkTex "p_l.tga"
		wwSetBlendMode glowMat 1 #add
		local body = asMesh (box name:"Body" length:100 width:100 height:10 material:(mkMat "wall" "wall.tga"))
		local part = asMesh (box name:"Part" pos:[20,0,10] material:glowMat)
		local partD = copy part
		partD.name = "Part_D"
		partD.pivot = [60,30,10] -- the same faces, but its pivot is not Part's
		local leftover = copy part
		leftover.name = "Part_E"
		local rubble = asMesh (box name:"Rubble_D" pos:[-30,0,10] material:(mkMat "rub" "p.tga"))
		for o in #(part, partD, leftover, rubble) do o.parent = body
		vb.addNode body; vb.addNode part
		vd.addNode partD; vd.addNode rubble; vd.addNode leftover
		hide leftover
		vd.on = false
		local vbase = tOut + "vbase.w3d", vvar = tOut + "vvar.w3d"
		rs = wwExportW3DList #(
			Dictionary #(#file, vbase) #(#type, #hierarchicalModel),
			Dictionary #(#file, vvar) #(#type, #hierarchicalModel) #(#skeleton, vbase) #(#layers, #("VBase", "VDamaged")) #(#variantSuffix, "_D") \
				#(#dropPasses, #(#(1, partD))) #(#textureSwaps, #(#("P.TGA", "p_Up.tga", partD, 0.5), #("p.tga", "p_d.tga", #(partD)), #("p_d.tga", "chain.tga")))
		) layers:"VBase" origin:body
		for x in rs do show x[#file] x
		check "list of Dictionary entries" (rs[1][#success] and rs[2][#success])
		local vnames = for m in rs[2][#meshes] collect m[#name]
		check "switched-off layer is exported, a hidden object on it is not" (vnames.count == 3 and findItem vnames "RUBBLE" > 0 and findItem vnames "PART_E" == 0)
		check "variant written under the base name" (findItem vnames "PART" > 0 and findItem vnames "PART_D" == 0)
		local bb = w3dHlodBones vbase, vbones = w3dHlodBones vvar
		check "variant uses the base part's bone" (vbones["PART"] == bb["PART"] and bb["PART"] != bb["BODY"])
		check "extra part falls back to its parent's bone" (vbones["RUBBLE"] == bb["BODY"])
		check "variant placed by the base part's pivot" (distance (w3dMeshMin vvar "PART") (w3dMeshMin vbase "PART") < 0.01)
		check "dropPasses on the listed object only" ((for m in rs[1][#meshes] where m[#name] == "PART" collect m[#passes])[1] == 2 and (for m in rs[2][#meshes] where m[#name] == "PART" collect m[#passes])[1] == 1)
		local faces = w3dFaceTextures vvar "PART" 1
		check "minUp swaps the upward faces" (faces.count == 12 and countOf faces "p_Up.tga" == 2 and countOf faces "p_d.tga" == 10)
		local tn = w3dTextureNames vvar "PART"
		check "to name written as given, unused textures left out" (tn.count == 2 and (for t in tn where exactly t "p_Up.tga" collect t).count == 1)
		check "swaps don't chain" (countOf faces "chain.tga" == 0 and (for w in rs[2][#warnings] where matchPattern w pattern:"*p_d.tga*not used*" collect w).count == 1)
		check "swap limited to objects" ((w3dFaceTextures vvar "RUBBLE" 1)[1] == "p.tga")
		rs = wwExportW3DList #(Dictionary #(#file, tOut + "vsel.w3d") #(#type, #hierarchicalModel) #(#nodes, #(body))) layers:"VBase"
		check "entry's objects replace the list's" (rs[1][#success] and rs[1][#meshes].count == 1)
		r = wwExportW3D (tOut + "vdup.w3d") type:#hierarchicalModel layers:#("VBase", "VDamaged") includeHidden:true variantSuffix:#("_D", "_E")
		show "two variants of one part" r
		check "two variants with one name is an error" (not r[#success] and matchPattern r[#errors][1] pattern:"*would both be written as*")
		r = wwExportW3D (tOut + "vnopass.w3d") type:#hierarchicalModel layers:"VBase" dropPasses:#(0, 1)
		check "dropping every pass is an error" (not r[#success] and matchPattern r[#errors][1] pattern:"*every pass*")
		r = wwExportW3D (tOut + "vdrop2.w3d") type:#hierarchicalModel layers:"VBase" dropPasses:2
		check "a dropPasses rule that drops nothing is warned" (r[#success] and (for w in r[#warnings] where matchPattern w pattern:"*pass 2 was not used*" collect w).count == 1)
		local tilted = asMesh (box name:"Tilted" pos:[0,-300,0] material:(mkMat "tilt" "t.tga"))
		rotate tilted (eulerangles 45 0 0)
		r = wwExportW3D (tOut + "vtilt.w3d") type:#hierarchicalModel nodes:#(tilted) textureSwaps:#(#("t.tga", "t_up.tga", undefined, 0.9))
		check "a minUp swap no face reaches is warned" ((for w in r[#warnings] where matchPattern w pattern:"*t.tga*facing up*" collect w).count == 1)
		r = wwExportW3D (tOut + "vtilt2.w3d") type:#hierarchicalModel nodes:#(tilted) textureSwaps:#(#("t.tga", "t_up.tga", undefined, 0.5))
		check "a minUp swap a face reaches is not warned" (r[#warnings].count == 0 and countOf (w3dFaceTextures (tOut + "vtilt2.w3d") "TILTED" 1) "t_up.tga" == 4) -- the top and one side both face up at 0.707
		check "batch runs are quiet, so no message box can block them" (GetQuietMode())
		for c in #("wwExportW3DList #(Dictionary #(#file, \"a\") #(#tpye, #skeleton))", "wwExportW3DList #(Dictionary #(#type, #skeleton))", "wwExportW3D \"a\" dropPasses:4", "wwExportW3D \"a\" variantSuffix:\"\"", "wwExportW3D \"a\" textureSwaps:#(#(\"a\", \"b\", 5))") do (
			local threw = false
			try (execute c) catch (threw = true; lg ("   threw: " + getCurrentException()))
			check ("bad argument: " + c) threw
		)

		-- animation: frames from 0, name, and visibility
		delete objects
		local root = asMesh (box name:"Root" material:(mkMat "r" "r.tga"))
		local blink = asMesh (box name:"Blink" pos:[0,0,20] material:(mkMat "b" "b.tga"))
		blink.parent = root
		local vc = bezier_float()
		blink.visibility = vc
		(addNewKey vc 0f).value = 0.0
		(addNewKey vc 30f).value = 0.0
		(addNewKey vc 31f).value = 1.0
		with animate on (at time 40 root.pos = [0,0,50])
		local abase = tOut + "visbase.w3d", aonly = tOut + "anim_b.w3d"
		rs = wwExportW3DList #(
			Dictionary #(#file, abase) #(#type, #hierarchicalAnimatedModel) #(#startFrame, 0) #(#endFrame, 20),
			Dictionary #(#file, aonly) #(#type, #pureAnimation) #(#skeleton, abase) #(#startFrame, 25) #(#endFrame, 35)
		)
		for x in rs do show x[#file] x
		local piv = w3dPivots abase
		local vis = w3dVisChannels abase
		check "hidden for the whole range is written as hidden" (vis.count == 1 and piv[vis[1][1] + 1] == "BLINK" and vis[1][2] == 0 and vis[1][3] == 20 and findString vis[1][5] "1" == undefined)
		local h = w3dAnimHeader aonly
		check "animation named after the file, on the skeleton's hierarchy" (h[1] == "ANIM_B" and h[2] == "VISBASE" and h[3] == 11)
		vis = w3dVisChannels aonly
		check "animation frames start at 0" (vis.count == 1 and vis[1][2] == 0 and vis[1][3] == 5 and vis[1][5] == "000000")

		-- a terrain export doesn't change the next animation export
		local tsk = tOut + "tsk.w3d", ta1 = tOut + "ta1.w3d", ta2 = tOut + "ta2.w3d"
		wwExportW3D tsk type:#skeleton
		wwExportW3D ta1 type:#pureAnimation skeleton:tsk startFrame:30 endFrame:45
		wwExportW3D (tOut + "terrain.w3d") type:#terrain
		wwExportW3D ta2 type:#pureAnimation skeleton:tsk startFrame:30 endFrame:45
		check "animation after a terrain export keeps its channels" (w3dCount ta1 0x202 > 0 and w3dCount ta2 0x202 == w3dCount ta1 0x202)

		-- a damaged skeleton file is an error
		local badsk = tOut + "badsk.w3d"
		copyStart tsk badsk 70
		r = wwExportW3D (tOut + "badanim.w3d") type:#pureAnimation skeleton:badsk startFrame:30 endFrame:45
		check "damaged skeleton is an error" (not r[#success] and (for e in r[#errors] where matchPattern e pattern:"*Unable to load hierarchy*" collect e).count == 1)

		-- objects that crashed the exporter
		resetMaxFile #noPrompt
		asMesh (box name:"Main" material:(mkMat "m" "m.tga"))
		local dz = asMesh (box name:"Flare" pos:[50,0,0])
		wwSetType dz 7
		asMesh (box name:"BUILDING_SPAWNER~1" pos:[100,0,0])
		r = wwExportW3D (tOut + "dzpx.w3d") type:#hierarchicalModel
		show "dazzle and proxy" r
		check "dazzle with no type is written as DEFAULT" (r[#success] and w3dText (tOut + "dzpx.w3d") 0x902 == "DEFAULT")
		check "proxy with a name cut before the ~ exports" r[#success]

		-- a Shell material (two sub-materials, not a Multi/Sub-Object) on faces with material ID 2
		delete objects
		local ds = asMesh (box name:"DS")
		ds.material = Shell_Material originalMaterial:(mkMat "a" "a.tga") bakedMaterial:(mkMat "b" "b.tga")
		for f = 1 to ds.numfaces do setFaceMatID ds f 2
		update ds
		r = wwExportW3D (tOut + "ds.w3d") type:#hierarchicalModel
		check "Shell material with ID 2 exports" (r[#success] and r[#meshes].count == 1)

		-- a Standard material's bitmap gets the mesh's UVs
		delete objects
		local sm = asMesh (box name:"Std" mapcoords:true)
		sm.material = standardMaterial diffuseMap:(bitmaptexture filename:"C:\\tex\\s.tga")
		r = wwExportW3D (tOut + "std.w3d") type:#hierarchicalModel
		check "Standard material has UVs" (r[#success] and (for v in w3dFloats (tOut + "std.w3d") 0x4A where v != 0.0 collect v).count > 0)

		-- the same texture with different flags stays two textures
		delete objects
		local ca = mkMat "ca" "same.tga", cb = mkMat "cb" "same.tga"
		ca.stage0clampu = true
		cb.stage0clampv = true
		local cm = multimaterial numsubs:2
		cm.materialList[1] = ca; cm.materialList[2] = cb
		local cbox = asMesh (box name:"Clamp" material:cm)
		for f = 1 to cbox.numfaces do setFaceMatID cbox f (if f <= 6 then 1 else 2)
		update cbox
		r = wwExportW3D (tOut + "clamp.w3d") type:#hierarchicalModel
		check "texture flags keep textures apart" (r[#success] and (w3dTextureNames (tOut + "clamp.w3d") "CLAMP").count == 2)

		-- a variant that isn't exported keeps its base
		delete objects
		asMesh (box name:"Hull" material:(mkMat "h" "h.tga"))
		local hd = asMesh (box name:"Hull_D" pos:[50,0,0] material:(mkMat "hd" "hd.tga"))
		wwSetExportGeoFlag hd false
		wwSetExportBoneFlag hd false
		r = wwExportW3D (tOut + "vkeep.w3d") type:#hierarchicalModel variantSuffix:"_D"
		check "variant that isn't exported keeps its base" (r[#success] and r[#meshes].count == 1 and r[#meshes][1][#name] == "HULL")

		-- MikkTSpace tangents: perpendicular to the normal, and on a flat-sided box the same as the usual ones
		resetMaxFile #noPrompt
		local tb = asMesh (box name:"Tan" mapcoords:true material:(mkMat "t" "t.tga"))
		wwSetNPatch tb true
		for uv in #("", " with mirrored UVs") do (
			if uv != "" do (addModifier tb (Uvwmap maptype:4 utile:-1); convertToMesh tb)
			local tf = tOut + "tan.w3d", tf2 = tOut + "tanmikk.w3d"
			wwExportW3D tf type:#hierarchicalModel mikkTSpace:false
			wwExportW3D tf2 type:#hierarchicalModel mikkTSpace:true
			local nrm = w3dFloats tf2 0x03, good = true
			for id in #(0x60, 0x61) do (
				local a = w3dFloats tf id, b = w3dFloats tf2 id
				if a.count == 0 or a.count != b.count or b.count != nrm.count then good = false
				else for i = 1 to b.count by 3 do (
					local va = [a[i], a[i+1], a[i+2]], vb = [b[i], b[i+1], b[i+2]], n = [nrm[i], nrm[i+1], nrm[i+2]]
					if distance va vb > 0.01 or abs (length vb - 1) > 0.01 or abs (dot vb n) > 0.01 do good = false
				)
			)
			check ("MikkTSpace tangents" + uv) good
		)

		-- variants on a model with levels of detail
		delete objects
		for i = 1 to 2 do (
			local org = dummy name:("Origin.0" + (i - 1) as string)
			for s in #("Hull", "Hull_D") do (
				local h = asMesh (box name:(s + ".0" + i as string) width:(if s == "Hull" then 10 else 20) material:(mkMat "h" "h.tga"))
				h.parent = org
			)
		)
		r = wwExportW3D (tOut + "vlod.w3d") type:#hierarchicalModel variantSuffix:"_D"
		show "variant levels of detail" r
		local wide = w3dMeshMins (tOut + "vlod.w3d")
		check "variants in every level of detail" (r[#success] and r[#meshes].count == 2 and wide.count == 2 and abs (wide[1] + 10) < 0.01 and abs (wide[2] + 10) < 0.01)

		-- skins: Zero Hour reads only the two-bone chunk
		try (
			delete objects
			local bones3 = for i = 1 to 3 collect (asMesh (box name:("Bone" + i as string) pos:[i * 40, 0, 0] width:10 length:10 height:10))
			local skinned = box name:"Skinned" length:20 width:120 height:10 pos:[80,0,0] lengthsegs:1 widthsegs:6 material:(mkMat "s" "s.tga")
			local sk = skin()
			addModifier skinned sk
			max modify mode
			select skinned
			modPanel.setCurrentObject sk
			for b in bones3 do skinOps.addBone sk b 1
			for v = 1 to skinOps.GetNumberVertices sk do skinOps.ReplaceVertexWeights sk v #(1, 2, 3) #(0.5, 0.3, 0.2)
			r = wwExportW3D (tOut + "skin.w3d") type:#hierarchicalModel
			show "skin" r
			check "a skin with 3 bones per vertex also has the two-bone chunk" (r[#success] and w3dCount (tOut + "skin.w3d") 0x0E == 1)
			r = wwExportW3D (tOut + "skin_simple.w3d") type:#simpleMesh nodes:#(skinned)
			show "skin as simple mesh" r
			check "a skin exported as a simple mesh is a normal mesh" (r[#success] and w3dCount (tOut + "skin_simple.w3d") 0x0E == 0 and (for w in r[#warnings] where matchPattern w pattern:"*is skinned*" collect w).count == 1)
		) catch (lg ("SKIP skin: " + getCurrentException()))
		lg "DONE"
	) catch (lg ("SCRIPT ERROR " + getCurrentException()))
	close tLog
)
