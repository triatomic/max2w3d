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
		lg "DONE"
	) catch (lg ("SCRIPT ERROR " + getCurrentException()))
	close tLog
)
