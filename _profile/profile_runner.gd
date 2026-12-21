extends Node

## Profiling harness. Usage:
##   Godot --path . res://_profile/profile_runner.tscn -- res://scenes/level_03.tscn [frames]
## Prints one JSON line per scene with averaged engine monitors plus the
## renderer's measured CPU/GPU frame times (the Visual Profiler's numbers).

const WARMUP := 90

var _scenes: PackedStringArray = []
var _frames := 300
var _features := ["outlines", "vignette", "shadows", "lights", "molelight", "otherlights", "parallax", "modulate"]

func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	for a in args:
		if a.begins_with("res://"):
			_scenes.append(a)
		elif a.begins_with("features="):
			_features = a.trim_prefix("features=").split(",")
		elif a.is_valid_int():
			_frames = int(a)
	if args.has("lowperf"):
		Progress.low_performance = true
		Progress.call("_apply_low_performance")
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	_run.call_deferred()

func _run() -> void:
	var vp_rid := get_viewport().get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(vp_rid, true)
	# Load levels the way the game does (change_scene_to_packed), with this
	# runner detached from current_scene so it survives each swap.
	get_tree().current_scene = null
	for path in _scenes:
		get_tree().change_scene_to_packed(load(path) as PackedScene)
		await get_tree().scene_changed
		var inst := get_tree().current_scene
		for i in WARMUP:
			await get_tree().process_frame
		var sums := {}
		var keys := {
			"process_us": Performance.TIME_PROCESS,
			"physics_us": Performance.TIME_PHYSICS_PROCESS,
			"draw_calls": Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME,
			"objects": Performance.RENDER_TOTAL_OBJECTS_IN_FRAME,
			"nodes": Performance.OBJECT_NODE_COUNT,
			"physics2d_active": Performance.PHYSICS_2D_ACTIVE_OBJECTS,
		}
		var frame_ms := 0.0
		var worst := 0.0
		var cpu := 0.0
		var gpu := 0.0
		var t := Time.get_ticks_usec()
		for i in _frames:
			await get_tree().process_frame
			var now := Time.get_ticks_usec()
			var dt := (now - t) / 1000.0
			t = now
			frame_ms += dt
			worst = maxf(worst, dt)
			if dt > 12.0 and OS.get_cmdline_user_args().has("hitch"):
				print("HITCH frame %d %.1f ms" % [i, dt])
			cpu += RenderingServer.viewport_get_measured_render_time_cpu(vp_rid) + RenderingServer.get_frame_setup_time_cpu()
			gpu += RenderingServer.viewport_get_measured_render_time_gpu(vp_rid)
			for k in keys:
				sums[k] = sums.get(k, 0.0) + Performance.get_monitor(keys[k])
		var out := {"scene": path.get_file(), "frame_ms": snappedf(frame_ms / _frames, 0.01),
			"worst_ms": snappedf(worst, 0.01),
			"render_cpu_ms": snappedf(cpu / _frames, 0.001), "render_gpu_ms": snappedf(gpu / _frames, 0.001)}
		for k in sums:
			out[k] = snappedf(sums[k] / _frames * (1000000.0 if k.ends_with("_us") else 1.0), 0.001)
		print("PROFILE ", JSON.stringify(out))
		if OS.get_cmdline_user_args().has("outlines"):
			for o in get_tree().root.find_children("Outline", "Sprite2D", true, false):
				var sp := o as Sprite2D
				var src = sp.get("_source")
				if src is AnimatedSprite2D:
					var ft = src.sprite_frames.get_frame_texture(src.animation, src.frame)
					print("FRAME anim=%s frame=%d cls=%s region=%s margin=%s atlas=%s atlas_size=%s filter_clip=%s" % [src.animation, src.frame, ft.get_class(), ft.get("region"), ft.get("margin"), ft.get("atlas").resource_path if ft.get("atlas") else null, ft.get("atlas").get_size() if ft.get("atlas") else null, ft.get("filter_clip")])
				print("OUTLINE %s vis=%s tex=%s region=%s gpos=%s srcpos=%s pad=%s bounds=%s a=%.2f" % [src.get_path() if src else null, sp.is_visible_in_tree(), sp.texture.get_size() if sp.texture else null, sp.region_rect, sp.global_position, src.global_position if src else null, sp.get("_pad"), (sp.material as ShaderMaterial).get_shader_parameter("uv_bounds"), sp.modulate.a])
		if OS.get_cmdline_user_args().has("nomat"):
			for o in get_tree().root.find_children("Outline", "Sprite2D", true, false):
				o.material = null
			for i in 3:
				await get_tree().process_frame
		if OS.get_cmdline_user_args().has("bossbar"):
			for n in get_tree().root.find_children("*", "RigidBody2D", true, false):
				if n.get("boss_after_dialogue") == true:
					n.set("_boss_health", 320.0)
					n.call("_create_boss_health_bar")
			for i in 40:
				await get_tree().process_frame
			if OS.get_cmdline_user_args().has("hover"):
				Input.warp_mouse(Vector2(576, 190))
				var ev := InputEventMouseMotion.new()
				ev.position = Vector2(576, 190)
				Input.parse_input_event(ev)
				for i in 30:
					await get_tree().process_frame
		if OS.get_cmdline_user_args().has("blackhole"):
			var snail: Node2D = null
			for n in get_tree().root.find_children("*", "RigidBody2D", true, false):
				if n.get("boss_after_dialogue") == true:
					snail = n
			var mole = get_tree().get_first_node_in_group("mole")
			var center: Vector2 = mole.global_position + Vector2(420, -160)
			# a few enemies around, as in the fight
			var gob := load("res://scenes/goblinenemy.tscn") as PackedScene
			for i in 4:
				var g := gob.instantiate() as Node2D
				snail.get_parent().add_child(g)
				g.global_position = center + Vector2(-500 + i * 260, 120)
			var cam := Camera2D.new()
			snail.get_parent().add_child(cam)
			cam.global_position = center
			cam.make_current()
			snail.set("_dialogue_focus_camera", cam)
			for i in 10:
				await get_tree().process_frame
			snail.call("_open_black_hole", center, Vector2(420, 360))
			var shots := [60, 150, 150, 120]
			var k := 0
			for w in shots:
				for i in w:
					await get_tree().process_frame
				get_viewport().get_texture().get_image().save_png("%s_bh%d.png" % [OS.get_cmdline_user_args()[OS.get_cmdline_user_args().find("blackhole") + 1], k])
				k += 1
		if OS.get_cmdline_user_args().has("settings"):
			SettingsMenu.open()
			for i in 40:
				await get_tree().process_frame
		if OS.get_cmdline_user_args().has("tint"):
			var seen := {}
			for o in get_tree().root.find_children("Outline", "Sprite2D", true, false):
				var tex: Texture2D = (o as Sprite2D).texture
				if tex == null or seen.has(tex):
					continue
				seen[tex] = true
				var t0 := Time.get_ticks_usec()
				var img := tex.get_image()
				print("TINT %s %s readback %.2f ms" % [tex.resource_path.get_file(), tex.get_size(), (Time.get_ticks_usec() - t0) / 1000.0])
		if OS.get_cmdline_user_args().has("gallery"):
			# Line every outlined thing up in front of the camera for a screenshot.
			var cam := get_viewport().get_camera_2d()
			var x := -500.0
			for o in get_tree().root.find_children("Outline", "Sprite2D", true, false):
				var owner_node = o.get_parent().get_parent()
				if owner_node is Node2D and owner_node.name != "CharacterBody2D2" and not owner_node.name.begins_with("Weapon"):
					owner_node.set_process(false)
					owner_node.set_physics_process(false)
					owner_node.global_position = cam.get_screen_center_position() + Vector2(x, -150 + (int(x) % 300))
					x += 130.0
					if x > 600.0:
						break
			for i in 20:
				await get_tree().process_frame
		for a in OS.get_cmdline_user_args():
			if a.begins_with("shot="):
				var img := get_viewport().get_texture().get_image()
				img.save_png(a.trim_prefix("shot=") + "_" + path.get_file().get_basename() + ".png")
		if OS.get_cmdline_user_args().has("lights"):
			for n in get_tree().root.find_children("*", "Light2D", true, false):
				var l := n as Light2D
				print("LIGHT %s enabled=%s shadow=%s scale=%s tex=%s gscale=%s cull=%d range_z=%d..%d blend=%d" % [l.get_path(), l.enabled, l.shadow_enabled, l.get("texture_scale"), l.get("texture").get_size() if l.get("texture") else null, l.global_scale, l.range_item_cull_mask, l.range_z_min, l.range_z_max, l.blend_mode])
		if OS.get_cmdline_user_args().has("visual"):
			await _visual_ab()
		if OS.get_cmdline_user_args().has("attrib"):
			await _attribute(inst)
	get_tree().quit()

func _measure(frames: int) -> float:
	var t := Time.get_ticks_usec()
	for i in frames:
		await get_tree().process_frame
	return (Time.get_ticks_usec() - t) / 1000.0 / frames

## Turns each script's _process/_physics_process off in turn (just those nodes,
## not their children) and reports how much frame time that saves.
func _attribute(scene: Node) -> void:
	var by_script := {}
	for n in get_tree().root.find_children("*", "", true, false):
		if n == self or n.get_script() == null:
			continue
		var key: String = (n.get_script() as Script).resource_path.get_file()
		if key == "":
			key = "<builtin>"
		if not by_script.has(key):
			by_script[key] = []
		by_script[key].append(n)
	var base := 0.0
	for r in 3:
		base += await _measure(200)
	base /= 3.0
	var rows := []
	for key in by_script:
		var nodes: Array = by_script[key]
		var states := []
		for n in nodes:
			if not is_instance_valid(n):
				states.append(null)
				continue
			states.append([n.is_processing(), n.is_physics_processing()])
			n.set_process(false)
			n.set_physics_process(false)
		var off := await _measure(200)
		for i in nodes.size():
			var n = nodes[i]
			if states[i] != null and is_instance_valid(n):
				n.set_process(states[i][0])
				n.set_physics_process(states[i][1])
		var b2 := await _measure(200)
		rows.append([((base + b2) / 2.0 - off) * 1000.0, key, nodes.size()])
		base = (base + b2) / 2.0
	rows.sort_custom(func(a, b): return a[0] > b[0])
	for r in rows.slice(0, 15):
		print("ATTRIB %s x%d saves %.0f us" % [r[1], r[2], r[0]])

func _set_feature(name: String, on: bool) -> void:
	for n in get_tree().root.find_children("*", "", true, false):
		match name:
			"outlines":
				if n.name == "OutlineLayer" and n is CanvasLayer:
					n.visible = on
			"vignette":
				if n.name == "VignetteLayer" and n is CanvasLayer:
					n.visible = on
			"shadows":
				if n is PointLight2D:
					if not n.has_meta("_ab"):
						n.set_meta("_ab", n.shadow_enabled)
					n.shadow_enabled = on and n.get_meta("_ab")
			"lights":
				if n is Light2D:
					n.enabled = on
			"molelight":
				if n is Light2D and n.name == "MoleLight":
					n.enabled = on
			"otherlights":
				if n is Light2D and n.name != "MoleLight":
					n.enabled = on
			"parallax":
				if n is ParallaxBackground:
					n.visible = on
			"vignette_script":
				if n.get_script() != null and (n.get_script() as Script).resource_path.ends_with("dynamic_vignette.gd"):
					n.set_process(on)
			"outline_script":
				if n.name == "Outline" and n is Sprite2D:
					n.set_process(on)
			"modulate":
				if n is CanvasModulate:
					n.visible = on

## Frame time with each visual feature hidden versus shown, alternating several
## times so thermal or background drift cancels out.
func _visual_ab() -> void:
	DisplayServer.window_set_size(Vector2i(1920, 1080))
	for i in 30:
		await get_tree().process_frame
	for feature in _features:
		var on := 0.0
		var off := 0.0
		for r in 4:
			_set_feature(feature, false)
			off += await _measure(150)
			_set_feature(feature, true)
			on += await _measure(150)
		print("VISUAL %s costs %.0f us (on %.2f ms, off %.2f ms)" % [feature, (on - off) / 4.0 * 1000.0, on / 4.0, off / 4.0])
