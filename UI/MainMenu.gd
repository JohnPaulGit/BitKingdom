extends Control

@export var game_scene_path: String = "res://Levels/Level1_BootMeadow.tscn"
@export var max_bonus_bits: int = 6

const SECTORS: Array[Dictionary] = [
	{
		"num": 1,
		"code": "SECTOR 01",
		"title": "BOOT MEADOW",
		"path": "res://Levels/Level1_BootMeadow.tscn",
		"color": "#2EC4B6",
		"desc": "Meet Elder Root & Byte. Clear the meadow's Glitch Bugs and reach the Data Gate.",
	},
	{
		"num": 2,
		"code": "SECTOR 02",
		"title": "MEMORY BUS",
		"path": "res://Levels/Level2_MemoryBus.tscn",
		"color": "#3A86FF",
		"desc": "Cross moving bus bridges and dodge corrupted spike lanes across the data gap.",
	},
	{
		"num": 3,
		"code": "SECTOR 03",
		"title": "OVERCLOCK CORE",
		"path": "res://Levels/Level3_OverclockCore.tscn",
		"color": "#FF9F1C",
		"desc": "Navigate high-voltage spike gauntlets. Last chance to upgrade at Byte's bay.",
	},
	{
		"num": 4,
		"code": "SECTOR 04",
		"title": "KERNEL CITADEL",
		"path": "res://Levels/Level4_KernelCitadel.tscn",
		"color": "#FF3D6E",
		"desc": "Confront Lord Glitch inside the corrupted core and restore Bit Kingdom.",
	},
]

# --- Scene & UI References ---
var _menu_center: CenterContainer
var _controls_panel: PanelContainer
var _controls_btn: Button
var _controls_close_btn: Button
var _audio_overlay: Control
var _audio_btn: Button
var _audio_close_btn: Button
var _audio_rows: Dictionary = {}
var _syncing_audio_ui: bool = false
var _start_btn: Button
var _sector_map_btn: Button
var _menu_buttons: Array[Button] = []
var _focused_button: Button = null

var _status_label: Label
var _title_label: Label
var _title_ghost_cyan: Label
var _title_ghost_pink: Label
var _desc_label: Label
var _progress_label: Label
var _bonus_hud_label: Label

# --- Sector Map References ---
var _sector_overlay: Control
var _sector_header_badge: Label
var _sector_stats_label: Label
var _sector_cards_hbox: HBoxContainer
var _sector_info_title: Label
var _sector_info_desc: Label
var _sector_reset_btn: Button
var _sector_close_btn: Button
var _sector_card_buttons: Array[Button] = []
var _reset_armed: bool = false
var _reset_timer: float = 0.0

# --- Background & FX Layers ---
var _layer_far: Node2D
var _layer_mid: Node2D
var _layer_near: Node2D
var _fx_layer: Node2D
var _crt_overlay: Control
var _transition_layer: CanvasLayer

# --- Living Runner & Bonus Bits ---
var _patch_runner: AnimatedSprite2D
var _bit_frames: SpriteFrames = null
var _runner_dir: int = 1
var _runner_vy: float = 0.0
var _runner_ground_y: float = 0.0
var _runner_is_grounded: bool = true
var _runner_launching: bool = false

var _bonus_bits: int = 0
var _bonus_streak: int = 0
var _bit_spawn_timer: float = 0.65
var _bonus_pickups: Array[Dictionary] = []

var _data_packets: Array[Dictionary] = []
var _trace_pulses: Array[Dictionary] = []

# --- State & Timers ---
var _is_transitioning: bool = false
var _boot_finished: bool = false
var _glitch_timer: float = 2.4
var _cursor_blink_timer: float = 0.0
var _cursor_visible: bool = true
var _status_text: String = "[ SYSTEM STATUS: CORRUPTED ]"

const RUNNER_BASE_SCALE := Vector2(0.22, 0.22)
const RUNNER_SPEED: float = 155.0
const RUNNER_JUMP_VELOCITY: float = -430.0
const RUNNER_GRAVITY: float = 1150.0
const BINARY_TOKENS: Array[String] = ["0", "1", "01", "10", "11", "0x1", "OK"]
const GLITCH_CHARS: String = "#$%@01!?"

# ==============================================================================
# 1. BUILT-IN GODOT LOOP
# ==============================================================================
func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_bit_frames = _load_bit_frames()
	_build_motherboard_bg()
	_build_menu_ui()
	_build_bonus_hud()
	_build_crt_overlay()
	_build_transition_layer()
	_refresh_campaign_ui()
	_play_boot_sequence()
	var am := get_node_or_null("/root/AudioManager")
	if am != null and am.has_signal("settings_changed"):
		am.settings_changed.connect(_sync_audio_ui)
	_sync_audio_ui()
	AudioManager.play_bgm("main_menu", 0.5, false, -2.5)

func _process(delta: float) -> void:
	_update_parallax(delta)
	_update_trace_pulses(delta)
	_update_data_packets(delta)
	_update_patch_runner(delta)
	_update_bonus_pickups(delta)
	_update_glitch_timer(delta)
	_update_button_cursor(delta)
	_update_reset_confirm(delta)

func _input(event: InputEvent) -> void:
	if _is_transitioning:
		return

	# Intercept Spacebar so jumping the runner never accidentally activates a focused button
	if event is InputEventKey and event.pressed and not event.echo:
		if event.physical_keycode == KEY_SPACE and not _is_any_popup_open():
			_try_runner_jump()
			get_viewport().set_input_as_handled()

func _unhandled_input(event: InputEvent) -> void:
	if _is_transitioning:
		return

	if event is InputEventKey and event.pressed and not event.echo:
		if event.physical_keycode == KEY_ESCAPE:
			if _sector_overlay and _sector_overlay.visible:
				_close_sector_map()
				get_viewport().set_input_as_handled()
				return
			if _controls_panel and _controls_panel.visible:
				_close_controls_popup()
				get_viewport().set_input_as_handled()
				return
			if _audio_overlay and _audio_overlay.visible:
				_close_audio_popup()
				get_viewport().set_input_as_handled()
				return

	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		if _is_any_popup_open():
			return
		_spawn_click_pulse(event.position)
		if _patch_runner:
			var near_patch: bool = event.position.distance_to(_patch_runner.position) < 110.0
			var on_bus_strip: bool = event.position.y >= _runner_ground_y - 120.0
			if near_patch or on_bus_strip:
				_try_runner_jump()

func _is_any_popup_open() -> bool:
	var ctrl_open: bool = _controls_panel != null and _controls_panel.visible
	var map_open: bool = _sector_overlay != null and _sector_overlay.visible
	var audio_open: bool = _audio_overlay != null and _audio_overlay.visible
	return ctrl_open or map_open or audio_open

# ==============================================================================
# 2. MOTHERBOARD BACKGROUND, RUNNER & BONUS BITS
# ==============================================================================
func _build_motherboard_bg() -> void:
	var vp: Vector2 = get_viewport_rect().size
	if vp == Vector2.ZERO:
		vp = Vector2(1152, 648)

	var bg := ColorRect.new()
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bg.color = Color("#12151F")
	add_child(bg)

	_layer_far = Node2D.new()
	_layer_mid = Node2D.new()
	_layer_near = Node2D.new()
	_fx_layer = Node2D.new()
	add_child(_layer_far)
	add_child(_layer_mid)
	add_child(_layer_near)
	add_child(_fx_layer)

	var chip_rects: Array[Rect2] = [
		Rect2(90, 90, 150, 90),
		Rect2(880, 110, 180, 105),
		Rect2(140, 410, 130, 110),
		Rect2(860, 390, 160, 95),
		Rect2(490, 75, 170, 65),
	]
	for r in chip_rects:
		var chip := ColorRect.new()
		chip.position = r.position
		chip.size = r.size
		chip.mouse_filter = Control.MOUSE_FILTER_IGNORE
		chip.color = Color("#181D2C")
		_layer_far.add_child(chip)

		var pin_count: int = int(r.size.x / 22.0)
		for p in pin_count:
			var pin := ColorRect.new()
			pin.size = Vector2(8, 6)
			pin.position = Vector2(r.position.x + 12 + p * 22, r.position.y - 6)
			pin.mouse_filter = Control.MOUSE_FILTER_IGNORE
			pin.color = Color("#FFC93C", 0.25)
			_layer_far.add_child(pin)

	var traces: Array[PackedVector2Array] = [
		PackedVector2Array([Vector2(-40, 150), Vector2(260, 150), Vector2(320, 210), Vector2(540, 210)]),
		PackedVector2Array([Vector2(1200, 180), Vector2(920, 180), Vector2(860, 250), Vector2(640, 250)]),
		PackedVector2Array([Vector2(-40, 460), Vector2(220, 460), Vector2(280, 390), Vector2(450, 390)]),
		PackedVector2Array([Vector2(1200, 440), Vector2(940, 440), Vector2(880, 370), Vector2(710, 370)]),
		PackedVector2Array([Vector2(220, -20), Vector2(220, 80), Vector2(290, 115), Vector2(430, 115)]),
		PackedVector2Array([Vector2(930, 668), Vector2(930, 560), Vector2(850, 520), Vector2(730, 520)]),
	]
	for idx in traces.size():
		var pts: PackedVector2Array = traces[idx]
		var is_teal: bool = idx % 2 == 0
		var line := Line2D.new()
		line.points = pts
		line.width = 3.0
		line.default_color = Color("#2EC4B6", 0.30) if is_teal else Color("#3A86FF", 0.32)
		_layer_mid.add_child(line)

		var end_pt: Vector2 = pts[pts.size() - 1]
		var pad := Polygon2D.new()
		pad.position = end_pt
		pad.color = Color("#7CF5FF", 0.52)
		pad.polygon = _make_circle_points(6.0, 12)
		_layer_mid.add_child(pad)

		var seg_lengths := PackedFloat32Array()
		var total_len: float = 0.0
		for s in range(pts.size() - 1):
			var d: float = pts[s].distance_to(pts[s + 1])
			seg_lengths.append(d)
			total_len += d

		var pulse_color: Color = Color("#7CF5FF") if is_teal else Color("#FFC93C")
		var pulse_root := Node2D.new()
		pulse_root.position = pts[0]

		var halo := Polygon2D.new()
		halo.color = Color(pulse_color, 0.28)
		halo.polygon = _make_circle_points(11.0, 12)
		pulse_root.add_child(halo)

		var core := Polygon2D.new()
		core.color = pulse_color
		core.polygon = _make_circle_points(4.2, 8)
		pulse_root.add_child(core)

		_layer_mid.add_child(pulse_root)
		_trace_pulses.append({
			"node": pulse_root,
			"pad": pad,
			"points": pts,
			"seg_lengths": seg_lengths,
			"total_len": total_len,
			"progress": randf_range(0.0, 0.85),
			"speed": randf_range(0.24, 0.40),
			"wait": 0.0,
		})

	for i in 14:
		var lbl := Label.new()
		lbl.text = BINARY_TOKENS[i % BINARY_TOKENS.size()]
		lbl.position = Vector2(randf_range(0.0, vp.x), randf_range(60.0, vp.y - 90.0))
		lbl.modulate = Color("#7CF5FF", 0.35) if i % 3 != 0 else Color("#FFC93C", 0.35)
		lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_layer_near.add_child(lbl)
		_data_packets.append({
			"node": lbl,
			"speed": randf_range(28.0, 68.0) * (-1.0 if i % 2 == 0 else 1.0),
		})

	_runner_ground_y = vp.y - 34.0
	var bus := ColorRect.new()
	bus.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	bus.offset_top = -18.0
	bus.offset_bottom = 0.0
	bus.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bus.color = Color("#1E2538")
	add_child(bus)

	_build_patch_runner(vp)

func _load_bit_frames() -> SpriteFrames:
	if not ResourceLoader.exists("res://Assets/Bit_Frames.svg"):
		return null
	var tex: Texture2D = load("res://Assets/Bit_Frames.svg") as Texture2D
	if tex == null:
		return null
	var frames := SpriteFrames.new()
	frames.add_animation(&"Spin")
	frames.set_animation_loop(&"Spin", true)
	frames.set_animation_speed(&"Spin", 14.0)
	for col in 12:
		var atlas := AtlasTexture.new()
		atlas.atlas = tex
		atlas.region = Rect2(col * 128, 0, 128, 128)
		frames.add_frame(&"Spin", atlas)
	return frames

func _build_patch_runner(vp: Vector2) -> void:
	if not ResourceLoader.exists("res://Assets/Patch_Frames.svg"):
		return
	var tex: Texture2D = load("res://Assets/Patch_Frames.svg")
	var frames := SpriteFrames.new()

	frames.add_animation(&"Run")
	frames.set_animation_loop(&"Run", true)
	frames.set_animation_speed(&"Run", 17.0)
	for col in 16:
		var atlas := AtlasTexture.new()
		atlas.atlas = tex
		atlas.region = Rect2(col * 512, 512, 512, 512)
		frames.add_frame(&"Run", atlas)

	frames.add_animation(&"Jump")
	frames.set_animation_loop(&"Jump", false)
	frames.set_animation_speed(&"Jump", 14.0)
	for col in 8:
		var j_atlas := AtlasTexture.new()
		j_atlas.atlas = tex
		j_atlas.region = Rect2(col * 512, 2560, 512, 512)
		frames.add_frame(&"Jump", j_atlas)

	_patch_runner = AnimatedSprite2D.new()
	_patch_runner.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	_patch_runner.sprite_frames = frames
	_patch_runner.scale = RUNNER_BASE_SCALE
	_patch_runner.position = Vector2(vp.x * 0.25, _runner_ground_y)
	_patch_runner.play(&"Run")
	add_child(_patch_runner)

func _try_runner_jump() -> void:
	if _patch_runner == null or not _runner_is_grounded or _runner_launching:
		return
	_runner_is_grounded = false
	_runner_vy = RUNNER_JUMP_VELOCITY

	_patch_runner.scale = Vector2(RUNNER_BASE_SCALE.x * 0.88, RUNNER_BASE_SCALE.y * 1.15)
	var tw := _patch_runner.create_tween()
	tw.tween_property(_patch_runner, "scale", RUNNER_BASE_SCALE, 0.12)

	_spawn_runner_sparks(_patch_runner.position + Vector2(0, 18), 3, false)

func _apply_runner_jump_frame(vy: float) -> void:
	if _patch_runner.animation != &"Jump":
		_patch_runner.play(&"Jump")
	_patch_runner.pause()

	if vy < -260.0:
		_patch_runner.frame = 0
	elif vy < -150.0:
		_patch_runner.frame = 1
	elif vy < -75.0:
		_patch_runner.frame = 2
	elif vy < 10.0:
		_patch_runner.frame = 3
	elif vy < 85.0:
		_patch_runner.frame = 4
	elif vy < 200.0:
		_patch_runner.frame = 5
	elif vy < 360.0:
		_patch_runner.frame = 6
	else:
		_patch_runner.frame = 7

func _update_patch_runner(delta: float) -> void:
	if _patch_runner == null:
		return
	var vp: Vector2 = get_viewport_rect().size
	var width: float = max(vp.x, 1152.0)
	_runner_ground_y = max(vp.y, 648.0) - 34.0

	if _runner_launching:
		_runner_vy += RUNNER_GRAVITY * 1.15 * delta
		_patch_runner.position.x += _runner_dir * (RUNNER_SPEED * 1.35) * delta
		_patch_runner.position.y += _runner_vy * delta
		_apply_runner_jump_frame(_runner_vy)
		return

	_patch_runner.position.x += _runner_dir * RUNNER_SPEED * delta
	if _patch_runner.position.x > width - 80.0:
		_runner_dir = -1
		_patch_runner.flip_h = true
	elif _patch_runner.position.x < 80.0:
		_runner_dir = 1
		_patch_runner.flip_h = false

	if not _runner_is_grounded:
		_runner_vy += RUNNER_GRAVITY * delta
		_patch_runner.position.y += _runner_vy * delta
		if _patch_runner.position.y >= _runner_ground_y:
			_patch_runner.position.y = _runner_ground_y
			_runner_vy = 0.0
			_runner_is_grounded = true
			_patch_runner.play(&"Run")

			# Soft landing squash
			_patch_runner.scale = Vector2(RUNNER_BASE_SCALE.x * 1.15, RUNNER_BASE_SCALE.y * 0.86)
			var tw := _patch_runner.create_tween()
			tw.tween_property(_patch_runner, "scale", RUNNER_BASE_SCALE, 0.11)
		else:
			_apply_runner_jump_frame(_runner_vy)
	else:
		_patch_runner.position.y = _runner_ground_y
		if _patch_runner.animation != &"Run":
			_patch_runner.play(&"Run")
			
func _is_menu_bonus_claimed() -> bool:
	var gs := get_node_or_null("/root/GameState")
	return gs != null and bool(gs.get("menu_bonus_claimed"))
	
func _update_bonus_pickups(delta: float) -> void:
	if _is_transitioning or _patch_runner == null:
		return

	if _bonus_bits < max_bonus_bits and _bonus_pickups.size() < 2:
		_bit_spawn_timer -= delta
		if _bit_spawn_timer <= 0.0:
			_spawn_bonus_bit()
			_bit_spawn_timer = randf_range(0.95, 1.55)

	for i in range(_bonus_pickups.size() - 1, -1, -1):
		var item: Dictionary = _bonus_pickups[i]
		var node: Node2D = item["node"]
		if not is_instance_valid(node):
			_bonus_pickups.remove_at(i)
			continue

		var phase: float = float(item["phase"]) + delta * 5.2
		item["phase"] = phase
		node.position.y = float(item["base_y"]) + sin(phase) * 5.5
		if not bool(item.get("uses_sprite", false)):
			node.rotation = sin(phase * 0.6) * 0.14

		var life: float = float(item["life"]) - delta
		item["life"] = life

		if node.position.distance_to(_patch_runner.position) <= 44.0:
			_bonus_pickups.remove_at(i)
			_collect_bonus_bit(item)
			if _bonus_bits >= max_bonus_bits:
				break
		elif life <= 0.0:
			_bonus_streak = 0
			var fade_tw := node.create_tween()
			fade_tw.tween_property(node, "modulate:a", 0.0, 0.25)
			fade_tw.tween_callback(node.queue_free)
			_bonus_pickups.remove_at(i)

func _spawn_bonus_bit() -> void:
	var vp: Vector2 = get_viewport_rect().size
	var width: float = max(vp.x, 1152.0)

	# Place ahead of Patch's patrol direction, well inside screen bounds
	var spawn_x: float = _patch_runner.position.x + _runner_dir * randf_range(190.0, 360.0)
	if spawn_x < 120.0 or spawn_x > width - 120.0:
		spawn_x = clamp(_patch_runner.position.x - _runner_dir * randf_range(190.0, 320.0), 120.0, width - 120.0)

	var base_y: float = _runner_ground_y - randf_range(62.0, 88.0)
	var is_gold: bool = _bonus_streak >= 2 and _bonus_bits <= max_bonus_bits - 2
	var bit_value: int = 2 if is_gold else 1

	var root := Node2D.new()
	root.position = Vector2(spawn_x, base_y)
	root.scale = Vector2(0.1, 0.1)

	var uses_sprite: bool = false
	if _bit_frames != null:
		uses_sprite = true
		var halo := Polygon2D.new()
		halo.polygon = _make_circle_points(22.0 if is_gold else 16.0, 14)
		halo.color = Color("#FFC93C", 0.34) if is_gold else Color("#7CF5FF", 0.22)
		root.add_child(halo)

		var coin := AnimatedSprite2D.new()
		coin.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
		coin.sprite_frames = _bit_frames
		coin.scale = Vector2(0.32, 0.32) if is_gold else Vector2(0.26, 0.26)
		coin.play(&"Spin")
		coin.frame = randi() % 12
		root.add_child(coin)

		if is_gold:
			var tag := Label.new()
			tag.text = "x2"
			tag.position = Vector2(-9.0, -34.0)
			tag.modulate = Color("#FFC93C")
			tag.add_theme_font_size_override("font_size", 11)
			tag.mouse_filter = Control.MOUSE_FILTER_IGNORE
			root.add_child(tag)
	else:
		var halo := Polygon2D.new()
		halo.polygon = PackedVector2Array([
			Vector2(0, -18), Vector2(14, 0), Vector2(0, 18), Vector2(-14, 0)
		])
		halo.color = Color("#FFC93C", 0.30) if is_gold else Color("#7CF5FF", 0.28)
		root.add_child(halo)

		var body := Polygon2D.new()
		body.polygon = PackedVector2Array([
			Vector2(0, -12), Vector2(9, 0), Vector2(0, 12), Vector2(-9, 0)
		])
		body.color = Color("#FFC93C") if is_gold else Color("#7CF5FF")
		root.add_child(body)

		var core := Polygon2D.new()
		core.polygon = PackedVector2Array([
			Vector2(0, -5), Vector2(4, 0), Vector2(0, 5), Vector2(-4, 0)
		])
		core.color = Color.WHITE
		root.add_child(core)

	_fx_layer.add_child(root)
	var pop_tw := root.create_tween()
	pop_tw.tween_property(root, "scale", Vector2.ONE, 0.20).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)

	_bonus_pickups.append({
		"node": root,
		"base_y": base_y,
		"phase": randf() * TAU,
		"value": bit_value,
		"is_gold": is_gold,
		"uses_sprite": uses_sprite,
		"life": 9.0,
	})

func _collect_bonus_bit(item: Dictionary) -> void:
	var node: Node2D = item["node"]
	var pos: Vector2 = node.position
	var val: int = int(item["value"])
	var is_gold: bool = bool(item["is_gold"])

	AudioManager.play_bit_pickup(is_gold)
	var gained: int = min(val, max_bonus_bits - _bonus_bits)
	_bonus_bits += gained
	_bonus_streak += 1

	node.queue_free()
	_spawn_runner_sparks(pos, 6 if is_gold else 4, is_gold)
	_spawn_bonus_popup(pos, "+%d BIT%s" % [gained, "S" if gained > 1 else ""], is_gold)
	_refresh_bonus_hud()

	# Clear remaining pickups once capped
	if _bonus_bits >= max_bonus_bits:
		for leftover in _bonus_pickups:
			var n: Node2D = leftover["node"]
			if is_instance_valid(n) and n != node:
				n.queue_free()
		_bonus_pickups.clear()

func _spawn_bonus_popup(pos: Vector2, text: String, is_gold: bool) -> void:
	var lbl := Label.new()
	lbl.text = text
	lbl.position = pos - Vector2(26, 18)
	lbl.modulate = Color("#FFC93C") if is_gold else Color("#7CF5FF")
	lbl.add_theme_font_size_override("font_size", 15)
	lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fx_layer.add_child(lbl)

	var tw := lbl.create_tween().set_parallel(true)
	tw.tween_property(lbl, "position:y", lbl.position.y - 36.0, 0.48)
	tw.tween_property(lbl, "modulate:a", 0.0, 0.48)
	tw.chain().tween_callback(lbl.queue_free)

func _spawn_runner_sparks(pos: Vector2, count: int, is_gold: bool) -> void:
	for i in count:
		var ang: float = TAU * float(i) / float(max(count, 1)) + randf_range(-0.3, 0.3)
		var bit := Label.new()
		bit.text = BINARY_TOKENS[randi() % BINARY_TOKENS.size()]
		bit.position = pos - Vector2(6, 8)
		bit.scale = Vector2(0.85, 0.85)
		bit.modulate = Color("#FFC93C") if (is_gold or i % 2 == 1) else Color("#7CF5FF")
		bit.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_fx_layer.add_child(bit)

		var drift := Vector2(cos(ang), sin(ang)) * randf_range(28.0, 56.0)
		var tw := bit.create_tween().set_parallel(true)
		tw.tween_property(bit, "position", bit.position + drift, 0.36)
		tw.tween_property(bit, "modulate:a", 0.0, 0.36)
		tw.chain().tween_callback(bit.queue_free)

func _build_bonus_hud() -> void:
	_bonus_hud_label = Label.new()
	_bonus_hud_label.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	_bonus_hud_label.offset_left = 20.0
	_bonus_hud_label.offset_right = 560.0
	_bonus_hud_label.offset_top = -42.0
	_bonus_hud_label.offset_bottom = -18.0
	_bonus_hud_label.modulate = Color("#FFC93C")
	_bonus_hud_label.add_theme_font_size_override("font_size", 14)
	_bonus_hud_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_bonus_hud_label)
	_refresh_bonus_hud()

func _refresh_bonus_hud() -> void:
	if _bonus_hud_label == null:
		return
	if _is_menu_bonus_claimed():
		_bonus_hud_label.text = "START BONUS: CLAIMED   •   [SPACE] or CLICK PATCH to Jump"
		_bonus_hud_label.modulate = Color("#64748B")
		return
	if _bonus_bits >= max_bonus_bits:
		_bonus_hud_label.text = "START BONUS: %d / %d BITS  [MAXED!]" % [_bonus_bits, max_bonus_bits]
		_bonus_hud_label.modulate = Color("#2EC4B6")
	else:
		_bonus_hud_label.text = "START BONUS: %d / %d BITS   •   [SPACE] or CLICK PATCH to Jump" % [_bonus_bits, max_bonus_bits]
		_bonus_hud_label.modulate = Color("#FFC93C")

func _update_parallax(delta: float) -> void:
	var vp: Vector2 = get_viewport_rect().size
	if vp == Vector2.ZERO:
		return
	var norm: Vector2 = (get_viewport().get_mouse_position() / vp) - Vector2(0.5, 0.5)
	_layer_far.position = _layer_far.position.lerp(-norm * 14.0, 6.0 * delta)
	_layer_mid.position = _layer_mid.position.lerp(-norm * 28.0, 6.0 * delta)
	_layer_near.position = _layer_near.position.lerp(-norm * 46.0, 6.0 * delta)

func _update_trace_pulses(delta: float) -> void:
	for p in _trace_pulses:
		var wait_time: float = p["wait"]
		var node: Node2D = p["node"]
		if wait_time > 0.0:
			p["wait"] = wait_time - delta
			node.visible = false
			continue

		node.visible = true
		var prog: float = p["progress"] + float(p["speed"]) * delta
		if prog >= 1.0:
			p["progress"] = 0.0
			p["wait"] = randf_range(0.45, 1.35)
			node.visible = false
			_pulse_pad(p["pad"])
		else:
			p["progress"] = prog
			node.position = _sample_polyline(p["points"], p["seg_lengths"], p["total_len"], prog)

func _pulse_pad(pad: Polygon2D) -> void:
	var tween := pad.create_tween().set_parallel(true)
	pad.scale = Vector2(1.75, 1.75)
	pad.color = Color("#FFFFFF", 0.95)
	tween.tween_property(pad, "scale", Vector2.ONE, 0.35).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tween.tween_property(pad, "color", Color("#7CF5FF", 0.52), 0.35)

func _sample_polyline(pts: PackedVector2Array, seg_lengths: PackedFloat32Array, total_len: float, t: float) -> Vector2:
	var target: float = clamp(t, 0.0, 1.0) * total_len
	var accum: float = 0.0
	for i in seg_lengths.size():
		var seg: float = seg_lengths[i]
		if target <= accum + seg:
			var frac: float = (target - accum) / max(seg, 0.001)
			return pts[i].lerp(pts[i + 1], frac)
		accum += seg
	return pts[pts.size() - 1]

func _update_data_packets(delta: float) -> void:
	var width: float = max(get_viewport_rect().size.x, 1152.0)
	for pkt in _data_packets:
		var lbl: Label = pkt["node"]
		lbl.position.x += float(pkt["speed"]) * delta
		if lbl.position.x > width + 30.0:
			lbl.position.x = -30.0
		elif lbl.position.x < -30.0:
			lbl.position.x = width + 30.0

func _spawn_click_pulse(pos: Vector2) -> void:
	var ring := Polygon2D.new()
	ring.position = pos
	ring.color = Color("#FFC93C", 0.75)
	ring.polygon = _make_circle_points(26.0, 16)
	ring.scale = Vector2(0.3, 0.3)
	_fx_layer.add_child(ring)

	var tween := ring.create_tween().set_parallel(true)
	tween.tween_property(ring, "scale", Vector2(1.8, 1.8), 0.35)
	tween.tween_property(ring, "modulate:a", 0.0, 0.35)
	tween.chain().tween_callback(ring.queue_free)

	_spawn_runner_sparks(pos, 4, false)

# ==============================================================================
# 3. MENU UI, BUTTON JUICE & KEYBOARD NAVIGATION
# ==============================================================================
func _build_menu_ui() -> void:
	var top_bar := ColorRect.new()
	top_bar.set_anchors_preset(Control.PRESET_TOP_WIDE)
	top_bar.offset_top = 0.0
	top_bar.offset_bottom = 8.0
	top_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top_bar.color = Color("#3A86FF")
	add_child(top_bar)

	var bottom_bar := ColorRect.new()
	bottom_bar.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	bottom_bar.offset_top = -8.0
	bottom_bar.offset_bottom = 0.0
	bottom_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bottom_bar.color = Color("#2EC4B6")
	add_child(bottom_bar)

	_menu_center = CenterContainer.new()
	_menu_center.set_anchors_preset(Control.PRESET_FULL_RECT)
	_menu_center.offset_bottom = -58.0 # Keep clear sky above Patch runner jumps
	_menu_center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_menu_center)

	var vbox := VBoxContainer.new()
	vbox.custom_minimum_size = Vector2(460, 0)
	vbox.add_theme_constant_override("separation", 10)
	_menu_center.add_child(vbox)

	_status_label = Label.new()
	_status_label.text = ""
	_status_label.custom_minimum_size = Vector2(0, 22)
	_status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status_label.modulate = Color("#FF3D6E")
	_status_label.add_theme_font_size_override("font_size", 14)
	vbox.add_child(_status_label)

	_title_label = Label.new()
	_title_label.text = "BIT KINGDOM"
	_title_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_title_label.modulate = Color("#FFC93C")
	_title_label.add_theme_font_size_override("font_size", 52)
	vbox.add_child(_title_label)

	_title_ghost_cyan = _create_title_ghost(Color("#7CF5FF", 0.65))
	_title_ghost_pink = _create_title_ghost(Color("#FF3D6E", 0.65))
	_title_label.add_child(_title_ghost_cyan)
	_title_label.add_child(_title_ghost_pink)

	_desc_label = Label.new()
	_desc_label.text = "A 2D Action Platformer inside an Old Computer"
	_desc_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_desc_label.modulate = Color("#7CF5FF")
	_desc_label.add_theme_font_size_override("font_size", 15)
	vbox.add_child(_desc_label)

	_progress_label = Label.new()
	_progress_label.text = ""
	_progress_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_progress_label.modulate = Color("#94A3B8")
	_progress_label.add_theme_font_size_override("font_size", 13)
	vbox.add_child(_progress_label)

	var spacer := Control.new()
	spacer.custom_minimum_size = Vector2(0, 6)
	vbox.add_child(spacer)

	_start_btn = _create_menu_button("▶  START SYSTEM RESTORE", Color("#3A86FF"), true)
	_start_btn.custom_minimum_size = Vector2(0, 46)
	_start_btn.pressed.connect(_on_start_pressed)
	vbox.add_child(_start_btn)

	_sector_map_btn = _create_menu_button("◈  SECTOR MAP  (0/4)", Color("#FFC93C"), true)
	_sector_map_btn.custom_minimum_size = Vector2(0, 46)
	_sector_map_btn.pressed.connect(_on_sector_map_pressed)
	vbox.add_child(_sector_map_btn)

	_controls_btn = _create_menu_button("?  CONTROLS & SKILLS", Color("#2EC4B6"), true)
	_controls_btn.custom_minimum_size = Vector2(0, 46)
	_controls_btn.pressed.connect(_on_controls_pressed)
	vbox.add_child(_controls_btn)

	_audio_btn = _create_menu_button("♪  AUDIO SETTINGS", Color("#7CF5FF"), true)
	_audio_btn.custom_minimum_size = Vector2(0, 46)
	_audio_btn.pressed.connect(_on_audio_pressed)
	vbox.add_child(_audio_btn)

	var quit_btn := _create_menu_button("✕  EXIT TO DESKTOP", Color("#FF5D5D"), true)
	quit_btn.custom_minimum_size = Vector2(0, 46)
	quit_btn.pressed.connect(_on_quit_pressed)
	vbox.add_child(quit_btn)

	_menu_buttons = [_start_btn, _sector_map_btn, _controls_btn, _audio_btn, quit_btn]
	_wire_button_navigation(_menu_buttons)

	_build_sector_map_popup()
	_build_controls_popup()
	_build_audio_popup()

func _create_title_ghost(tint: Color) -> Label:
	var ghost := Label.new()
	ghost.text = "BIT KINGDOM"
	ghost.set_anchors_preset(Control.PRESET_FULL_RECT)
	ghost.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	ghost.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	ghost.modulate = tint
	ghost.add_theme_font_size_override("font_size", 52)
	ghost.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ghost.visible = false
	return ghost

func _create_menu_button(label_text: String, accent: Color, track_focus: bool = false) -> Button:
	var btn := Button.new()
	btn.text = label_text
	btn.set_meta("base_text", label_text)
	btn.custom_minimum_size = Vector2(0, 50)
	btn.add_theme_font_size_override("font_size", 17)

	var normal := StyleBoxFlat.new()
	normal.bg_color = Color("#1E2333", 0.94)
	normal.border_color = accent
	normal.set_border_width_all(3)
	normal.set_corner_radius_all(8)
	btn.add_theme_stylebox_override("normal", normal)

	var hover := normal.duplicate()
	hover.bg_color = Color("#2A3248")
	hover.border_color = Color("#FFC93C")
	btn.add_theme_stylebox_override("hover", hover)

	var focus_style := normal.duplicate()
	focus_style.bg_color = Color("#2A3248", 0.45)
	focus_style.border_color = Color("#FFC93C")
	btn.add_theme_stylebox_override("focus", focus_style)

	var pressed := normal.duplicate()
	pressed.bg_color = accent
	btn.add_theme_stylebox_override("pressed", pressed)

	if track_focus:
		btn.mouse_entered.connect(func() -> void:
			if not _is_transitioning and not _is_any_popup_open():
				btn.grab_focus()
		)
		btn.focus_entered.connect(func() -> void: _on_button_focused(btn))
		btn.focus_exited.connect(func() -> void: _on_button_unfocused(btn))

	btn.mouse_entered.connect(func() -> void: AudioManager.play_sfx("ui_hover", -5.0, 1.0, 0.03))
	btn.pressed.connect(func() -> void: AudioManager.play_sfx("ui_click", -3.0, 1.0, 0.03))
	return btn

func _wire_button_navigation(buttons: Array[Button]) -> void:
	for i in buttons.size():
		var prev_btn: Button = buttons[(i - 1 + buttons.size()) % buttons.size()]
		var next_btn: Button = buttons[(i + 1) % buttons.size()]
		buttons[i].focus_neighbor_top = buttons[i].get_path_to(prev_btn)
		buttons[i].focus_neighbor_bottom = buttons[i].get_path_to(next_btn)

func _on_button_focused(btn: Button) -> void:
	_focused_button = btn
	_cursor_visible = true
	_cursor_blink_timer = 0.0
	_refresh_focused_button_text()

	btn.pivot_offset = btn.size * 0.5
	var tween := btn.create_tween()
	tween.tween_property(btn, "scale", Vector2(1.035, 1.035), 0.10).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)

func _on_button_unfocused(btn: Button) -> void:
	if _focused_button == btn:
		_focused_button = null
	btn.text = str(btn.get_meta("base_text", btn.text))

	btn.pivot_offset = btn.size * 0.5
	var tween := btn.create_tween()
	tween.tween_property(btn, "scale", Vector2.ONE, 0.10).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)

func _update_button_cursor(delta: float) -> void:
	if _focused_button == null or not is_instance_valid(_focused_button):
		return
	_cursor_blink_timer += delta
	if _cursor_blink_timer >= 0.42:
		_cursor_blink_timer = 0.0
		_cursor_visible = not _cursor_visible
		_refresh_focused_button_text()

func _refresh_focused_button_text() -> void:
	if _focused_button == null:
		return
	var base: String = str(_focused_button.get_meta("base_text", ""))
	var suffix: String = "  _" if _cursor_visible else "   "
	_focused_button.text = ">  " + base + suffix

func _set_button_base_text(btn: Button, text: String) -> void:
	if btn == null:
		return
	btn.set_meta("base_text", text)
	if _focused_button == btn:
		_refresh_focused_button_text()
	else:
		btn.text = text

func _get_campaign_snapshot() -> Dictionary:
	var gs := get_node_or_null("/root/GameState")
	if gs == null:
		return {
			"coins": 0,
			"unlocked": 1,
			"cleared": [],
			"hp": 3,
			"min_dmg": 1,
			"max_dmg": 3,
			"clock_lvl": 0,
		}
	return {
		"coins": int(gs.coins),
		"unlocked": clampi(int(gs.unlocked_sector), 1, SECTORS.size()),
		"cleared": gs.cleared_sectors,
		"hp": gs.get_max_hp() if gs.has_method("get_max_hp") else 3,
		"min_dmg": gs.get_slash_min_damage() if gs.has_method("get_slash_min_damage") else 1,
		"max_dmg": gs.get_slash_max_damage() if gs.has_method("get_slash_max_damage") else 3,
		"clock_lvl": int(gs.cooldown_upgrade_level),
	}

func _get_continue_sector_num() -> int:
	var snap: Dictionary = _get_campaign_snapshot()
	var cleared_list: Array = snap["cleared"]
	if cleared_list.size() >= SECTORS.size():
		return 1
	return int(snap["unlocked"])

func _refresh_campaign_ui() -> void:
	var snap: Dictionary = _get_campaign_snapshot()
	var cleared_list: Array = snap["cleared"]
	var cleared_count: int = cleared_list.size()
	var unlocked: int = int(snap["unlocked"])

	if cleared_count >= SECTORS.size():
		_status_text = "[ SYSTEM STATUS: RESTORED (4/4) ]"
		_status_label.modulate = Color("#2EC4B6")
		_set_button_base_text(_start_btn, "▶  REPLAY — SECTOR 01")
	elif cleared_count > 0 or unlocked > 1:
		_status_text = "[ SYSTEM STATUS: RESTORING (%d/4) ]" % cleared_count
		_status_label.modulate = Color("#FFC93C")
		_set_button_base_text(_start_btn, "▶  CONTINUE — SECTOR 0%d" % unlocked)
	else:
		_status_text = "[ SYSTEM STATUS: CORRUPTED ]"
		_status_label.modulate = Color("#FF3D6E")
		_set_button_base_text(_start_btn, "▶  START SYSTEM RESTORE")

	if _boot_finished and not _is_transitioning:
		_status_label.text = _status_text

	_set_button_base_text(_sector_map_btn, "◈  SECTOR MAP  (%d/4)" % cleared_count)
	_progress_label.text = "SAVED: %d BITS   •   SHELL HP: %d   •   BLADE: %d–%d DMG   •   CLOCK LV.%d" % [
		int(snap["coins"]),
		int(snap["hp"]),
		int(snap["min_dmg"]),
		int(snap["max_dmg"]),
		int(snap["clock_lvl"]),
	]

# ==============================================================================
# 4. MOTHERBOARD SECTOR MAP OVERLAY
# ==============================================================================
func _build_sector_map_popup() -> void:
	_sector_overlay = Control.new()
	_sector_overlay.visible = false
	_sector_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	_sector_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_sector_overlay)

	var dim := ColorRect.new()
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.color = Color("#080B12", 0.78)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	_sector_overlay.add_child(dim)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_sector_overlay.add_child(center)

	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(884, 0)
	var style := StyleBoxFlat.new()
	style.bg_color = Color("#131826", 0.98)
	style.border_color = Color("#3A86FF")
	style.set_border_width_all(3)
	style.set_corner_radius_all(12)
	style.set_content_margin_all(22)
	panel.add_theme_stylebox_override("panel", style)
	center.add_child(panel)

	var main_vbox := VBoxContainer.new()
	main_vbox.add_theme_constant_override("separation", 12)
	panel.add_child(main_vbox)

	# Header
	var header_hbox := HBoxContainer.new()
	main_vbox.add_child(header_hbox)

	var title := Label.new()
	title.text = "MOTHERBOARD SECTOR MAP"
	title.modulate = Color("#FFC93C")
	title.add_theme_font_size_override("font_size", 22)
	header_hbox.add_child(title)

	var h_spacer := Control.new()
	h_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header_hbox.add_child(h_spacer)

	_sector_header_badge = Label.new()
	_sector_header_badge.text = "0 / 4 SECTORS RESTORED"
	_sector_header_badge.modulate = Color("#7CF5FF")
	_sector_header_badge.add_theme_font_size_override("font_size", 14)
	header_hbox.add_child(_sector_header_badge)

	_sector_stats_label = Label.new()
	_sector_stats_label.text = ""
	_sector_stats_label.modulate = Color("#94A3B8")
	_sector_stats_label.add_theme_font_size_override("font_size", 13)
	main_vbox.add_child(_sector_stats_label)

	# Circuit nodes row (4 sector cards + 3 trace connectors)
	_sector_cards_hbox = HBoxContainer.new()
	_sector_cards_hbox.alignment = BoxContainer.ALIGNMENT_CENTER
	_sector_cards_hbox.add_theme_constant_override("separation", 0)
	main_vbox.add_child(_sector_cards_hbox)

	# Info box below cards
	var info_panel := PanelContainer.new()
	info_panel.custom_minimum_size = Vector2(0, 68)
	var info_style := StyleBoxFlat.new()
	info_style.bg_color = Color("#1A2133")
	info_style.border_color = Color("#2A354F")
	info_style.set_border_width_all(2)
	info_style.set_corner_radius_all(8)
	info_style.set_content_margin_all(12)
	info_panel.add_theme_stylebox_override("panel", info_style)
	main_vbox.add_child(info_panel)

	var info_vbox := VBoxContainer.new()
	info_vbox.add_theme_constant_override("separation", 4)
	info_panel.add_child(info_vbox)

	_sector_info_title = Label.new()
	_sector_info_title.modulate = Color("#7CF5FF")
	_sector_info_title.add_theme_font_size_override("font_size", 15)
	info_vbox.add_child(_sector_info_title)

	_sector_info_desc = Label.new()
	_sector_info_desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_sector_info_desc.modulate = Color("#E2E8F0")
	_sector_info_desc.add_theme_font_size_override("font_size", 13)
	info_vbox.add_child(_sector_info_desc)

	# Footer
	var footer_hbox := HBoxContainer.new()
	footer_hbox.add_theme_constant_override("separation", 12)
	main_vbox.add_child(footer_hbox)

	_sector_reset_btn = _create_menu_button("RESET SAVE", Color("#FF5D5D"), false)
	_sector_reset_btn.custom_minimum_size = Vector2(180, 42)
	_sector_reset_btn.add_theme_font_size_override("font_size", 14)
	_sector_reset_btn.pressed.connect(_on_reset_save_pressed)
	footer_hbox.add_child(_sector_reset_btn)

	var f_spacer := Control.new()
	f_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	footer_hbox.add_child(f_spacer)

	_sector_close_btn = _create_menu_button("CLOSE  [ESC]", Color("#7CF5FF"), false)
	_sector_close_btn.custom_minimum_size = Vector2(180, 42)
	_sector_close_btn.add_theme_font_size_override("font_size", 14)
	_sector_close_btn.pressed.connect(_close_sector_map)
	footer_hbox.add_child(_sector_close_btn)

func _rebuild_sector_cards() -> void:
	for child in _sector_cards_hbox.get_children():
		child.queue_free()
	_sector_card_buttons.clear()

	var snap: Dictionary = _get_campaign_snapshot()
	var cleared_list: Array = snap["cleared"]
	var unlocked_max: int = int(snap["unlocked"])
	var cleared_count: int = cleared_list.size()

	_sector_header_badge.text = "%d / %d SECTORS RESTORED" % [cleared_count, SECTORS.size()]
	_sector_header_badge.modulate = Color("#2EC4B6") if cleared_count >= SECTORS.size() else Color("#7CF5FF")

	var bonus_note: String = "   •   MENU BONUS: +%d BITS" % _bonus_bits if _bonus_bits > 0 else ""
	_sector_stats_label.text = "SAVED: %d BITS   •   SHELL HP: %d   •   BLADE: %d–%d DMG   •   CLOCK LV.%d%s" % [
		int(snap["coins"]),
		int(snap["hp"]),
		int(snap["min_dmg"]),
		int(snap["max_dmg"]),
		int(snap["clock_lvl"]),
		bonus_note,
	]

	var campaign_complete: bool = cleared_count >= SECTORS.size()
	var selectable_buttons: Array[Button] = []

	for i in SECTORS.size():
		var data: Dictionary = SECTORS[i]
		var num: int = int(data["num"])
		var is_cleared: bool = cleared_list.has(num)
		var is_unlocked: bool = num <= unlocked_max
		var can_deploy: bool = is_unlocked and (campaign_complete or num == unlocked_max)
		var accent := Color(str(data["color"]))

		var card := _create_sector_card(data, is_unlocked, is_cleared, can_deploy, accent)
		_sector_cards_hbox.add_child(card)
		_sector_card_buttons.append(card)
		if can_deploy:
			selectable_buttons.append(card)

		if i < SECTORS.size() - 1:
			var next_unlocked: bool = (num + 1) <= unlocked_max
			var connector := _create_trace_connector(is_cleared, next_unlocked)
			_sector_cards_hbox.add_child(connector)

	# Wire horizontal arrow navigation across selectable cards + footer
	for idx in selectable_buttons.size():
		var btn: Button = selectable_buttons[idx]
		if idx > 0:
			btn.focus_neighbor_left = btn.get_path_to(selectable_buttons[idx - 1])
		if idx < selectable_buttons.size() - 1:
			btn.focus_neighbor_right = btn.get_path_to(selectable_buttons[idx + 1])
		btn.focus_neighbor_bottom = btn.get_path_to(_sector_close_btn)

	if not selectable_buttons.is_empty():
		var return_target: Button = selectable_buttons[selectable_buttons.size() - 1]
		_sector_close_btn.focus_neighbor_top = _sector_close_btn.get_path_to(return_target)
		_sector_reset_btn.focus_neighbor_top = _sector_reset_btn.get_path_to(selectable_buttons[0])
		_sector_reset_btn.focus_neighbor_right = _sector_reset_btn.get_path_to(_sector_close_btn)
		_sector_close_btn.focus_neighbor_left = _sector_close_btn.get_path_to(_sector_reset_btn)

	var focus_num: int = clampi(unlocked_max, 1, SECTORS.size())
	_update_sector_info(SECTORS[focus_num - 1], true, cleared_list.has(focus_num), true)

func _create_sector_card(data: Dictionary, is_unlocked: bool, is_cleared: bool, can_deploy: bool, accent: Color) -> Button:
	var num: int = int(data["num"])
	var btn := Button.new()
	btn.custom_minimum_size = Vector2(188, 174)
	btn.disabled = not can_deploy
	btn.focus_mode = Control.FOCUS_ALL if can_deploy else Control.FOCUS_NONE
	btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if can_deploy else Control.CURSOR_FORBIDDEN

	var border_col: Color
	if is_cleared and can_deploy:
		border_col = Color("#2EC4B6")
	elif is_cleared:
		border_col = Color("#2A6F6A")
	elif is_unlocked:
		border_col = accent
	else:
		border_col = Color("#374151")

	var normal := StyleBoxFlat.new()
	normal.bg_color = Color("#1B2234", 0.98) if can_deploy else Color("#121622", 0.90)
	normal.border_color = border_col
	normal.set_border_width_all(3)
	normal.set_corner_radius_all(10)
	btn.add_theme_stylebox_override("normal", normal)

	var hover := normal.duplicate()
	hover.bg_color = Color("#242E46")
	hover.border_color = Color("#FFC93C")
	btn.add_theme_stylebox_override("hover", hover)

	var focus_style := hover.duplicate()
	btn.add_theme_stylebox_override("focus", focus_style)

	var disabled_style := normal.duplicate()
	disabled_style.bg_color = Color("#111520", 0.85)
	disabled_style.border_color = Color("#2D3548")
	btn.add_theme_stylebox_override("disabled", disabled_style)

	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.add_theme_constant_override("margin_left", 12)
	margin.add_theme_constant_override("margin_right", 12)
	margin.add_theme_constant_override("margin_top", 12)
	margin.add_theme_constant_override("margin_bottom", 12)
	btn.add_child(margin)

	var vbox := VBoxContainer.new()
	vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_theme_constant_override("separation", 6)
	margin.add_child(vbox)

	# Biome accent strip
	var bar := ColorRect.new()
	bar.custom_minimum_size = Vector2(0, 6)
	bar.color = accent if is_unlocked else Color("#374151")
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_child(bar)

	# Status badge
	var status_lbl := Label.new()
	status_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	status_lbl.add_theme_font_size_override("font_size", 11)
	if is_cleared:
		status_lbl.text = "● RESTORED"
		status_lbl.modulate = Color("#2EC4B6")
	elif is_unlocked:
		status_lbl.text = "▸ ACTIVE"
		status_lbl.modulate = Color("#FFC93C")
	else:
		status_lbl.text = "✕ LOCKED"
		status_lbl.modulate = Color("#64748B")
	vbox.add_child(status_lbl)

	# Sector code & title
	var code_lbl := Label.new()
	code_lbl.text = str(data["code"])
	code_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	code_lbl.modulate = Color("#94A3B8") if is_unlocked else Color("#475569")
	code_lbl.add_theme_font_size_override("font_size", 12)
	vbox.add_child(code_lbl)

	var title_lbl := Label.new()
	title_lbl.text = str(data["title"])
	title_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	title_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	title_lbl.modulate = Color("#F8FAFC") if is_unlocked else Color("#64748B")
	title_lbl.add_theme_font_size_override("font_size", 15)
	vbox.add_child(title_lbl)

	var spacer := Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_child(spacer)

	var action_lbl := Label.new()
	action_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	action_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	action_lbl.add_theme_font_size_override("font_size", 13)
	if is_cleared and can_deploy:
		action_lbl.text = "[ REPLAY ]"
		action_lbl.modulate = Color("#7CF5FF")
	elif is_cleared:
		action_lbl.text = "[ SEALED ]"
		action_lbl.modulate = Color("#64748B")
	elif is_unlocked:
		action_lbl.text = "[ DEPLOY ]"
		action_lbl.modulate = Color("#FFC93C")
	else:
		action_lbl.text = "[ OFFLINE ]"
		action_lbl.modulate = Color("#475569")
	vbox.add_child(action_lbl)

	btn.mouse_entered.connect(func() -> void:
		_update_sector_info(data, is_unlocked, is_cleared, can_deploy)
		if can_deploy and not _is_transitioning and _sector_overlay.visible:
			btn.grab_focus()
	)
	btn.focus_entered.connect(func() -> void:
		_update_sector_info(data, is_unlocked, is_cleared, can_deploy)
		btn.pivot_offset = btn.size * 0.5
		var tw := btn.create_tween()
		tw.tween_property(btn, "scale", Vector2(1.04, 1.04), 0.09)
	)
	btn.focus_exited.connect(func() -> void:
		btn.pivot_offset = btn.size * 0.5
		var tw := btn.create_tween()
		tw.tween_property(btn, "scale", Vector2.ONE, 0.09)
	)
	btn.mouse_entered.connect(func() -> void:
		if can_deploy:
			AudioManager.play_sfx("ui_hover", -5.0, 1.0, 0.03)
	)
	btn.pressed.connect(func() -> void: AudioManager.play_sfx("ui_click", -3.0, 1.0, 0.03))
	btn.pressed.connect(_on_sector_card_pressed.bind(num))

	return btn

func _create_trace_connector(prev_cleared: bool, next_unlocked: bool) -> Control:
	var wrap := Control.new()
	wrap.custom_minimum_size = Vector2(28, 174)
	wrap.mouse_filter = Control.MOUSE_FILTER_IGNORE

	var line_col: Color
	if prev_cleared:
		line_col = Color("#2EC4B6")
	elif next_unlocked:
		line_col = Color("#FFC93C", 0.8)
	else:
		line_col = Color("#2D3548")

	var line := ColorRect.new()
	line.color = line_col
	line.set_anchors_preset(Control.PRESET_HCENTER_WIDE)
	line.anchor_top = 0.5
	line.anchor_bottom = 0.5
	line.offset_top = -3.0
	line.offset_bottom = 3.0
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	wrap.add_child(line)

	var node_dot := ColorRect.new()
	node_dot.color = Color("#7CF5FF") if prev_cleared else line_col
	node_dot.set_anchors_preset(Control.PRESET_CENTER)
	node_dot.offset_left = -5.0
	node_dot.offset_right = 5.0
	node_dot.offset_top = -5.0
	node_dot.offset_bottom = 5.0
	node_dot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	wrap.add_child(node_dot)

	return wrap

func _update_sector_info(data: Dictionary, is_unlocked: bool, is_cleared: bool, can_deploy: bool) -> void:
	var num: int = int(data["num"])
	var prefix: String = str(data["code"]) + " // " + str(data["title"])
	if is_cleared and not can_deploy:
		_sector_info_title.text = prefix + "  —  RESTORED (LOCKED IN RUN)"
		_sector_info_title.modulate = Color("#64748B")
		_sector_info_desc.text = str(data["desc"]) + "  Earlier sectors are locked during an active run to prevent carrying higher-level upgrades back. Complete Sector 04 to unlock replays, or use RESET SAVE to restart fresh."
	elif is_cleared:
		_sector_info_title.text = prefix + "  —  RESTORED"
		_sector_info_title.modulate = Color("#2EC4B6")
		_sector_info_desc.text = str(data["desc"])
	elif is_unlocked:
		_sector_info_title.text = prefix + "  —  READY TO DEPLOY"
		_sector_info_title.modulate = Color("#FFC93C")
		var suffix: String = "  (+%d Menu Bonus Bits will transfer on launch!)" % _bonus_bits if _bonus_bits > 0 else ""
		_sector_info_desc.text = str(data["desc"]) + suffix
	else:
		_sector_info_title.text = prefix + "  —  LOCKED"
		_sector_info_title.modulate = Color("#64748B")
		_sector_info_desc.text = "Restore Sector 0%d to establish the bus connection to this sector." % max(num - 1, 1)

func _on_sector_map_pressed() -> void:
	if _is_transitioning:
		return
	_disarm_reset_btn()
	_rebuild_sector_cards()
	_sector_overlay.visible = true
	_sector_overlay.modulate.a = 0.0
	var tw := create_tween()
	tw.tween_property(_sector_overlay, "modulate:a", 1.0, 0.14)

	var snap: Dictionary = _get_campaign_snapshot()
	var focus_idx: int = clampi(int(snap["unlocked"]) - 1, 0, _sector_card_buttons.size() - 1)
	if not _sector_card_buttons.is_empty():
		var target_btn: Button = _sector_card_buttons[focus_idx]
		if not target_btn.disabled:
			target_btn.grab_focus()
		else:
			_sector_close_btn.grab_focus()

func _close_sector_map() -> void:
	_disarm_reset_btn()
	_sector_overlay.visible = false
	if _sector_map_btn:
		_sector_map_btn.grab_focus()

func _on_sector_card_pressed(sector_num: int) -> void:
	if _is_transitioning:
		return
	var snap: Dictionary = _get_campaign_snapshot()
	var cleared_list: Array = snap["cleared"]
	var unlocked_max: int = int(snap["unlocked"])
	var campaign_complete: bool = cleared_list.size() >= SECTORS.size()
	if sector_num < 1 or sector_num > SECTORS.size() or sector_num > unlocked_max:
		return
	if not campaign_complete and sector_num != unlocked_max:
		return
	var idx: int = clampi(sector_num - 1, 0, SECTORS.size() - 1)
	var target_path: String = str(SECTORS[idx]["path"])
	_sector_overlay.visible = false
	_launch_scene(target_path, sector_num)

func _on_reset_save_pressed() -> void:
	if not _reset_armed:
		_reset_armed = true
		_reset_timer = 3.5
		_sector_reset_btn.text = "CONFIRM RESET?"
		return

	_disarm_reset_btn()
	var gs := get_node_or_null("/root/GameState")
	if gs != null and gs.has_method("reset_save"):
		gs.reset_save()
	_refresh_campaign_ui()
	_rebuild_sector_cards()
	if not _sector_card_buttons.is_empty():
		_sector_card_buttons[0].grab_focus()

func _update_reset_confirm(delta: float) -> void:
	if not _reset_armed:
		return
	_reset_timer -= delta
	if _reset_timer <= 0.0:
		_disarm_reset_btn()

func _disarm_reset_btn() -> void:
	_reset_armed = false
	_reset_timer = 0.0
	if _sector_reset_btn != null:
		_sector_reset_btn.text = "RESET SAVE"

# ==============================================================================
# 5. CONTROLS POPUP, BOOT-IN SEQUENCE, TITLE GLITCH & CRT OVERLAY
# ==============================================================================
func _build_controls_popup() -> void:
	_controls_panel = PanelContainer.new()
	_controls_panel.visible = false
	_controls_panel.set_anchors_preset(Control.PRESET_CENTER)
	_controls_panel.custom_minimum_size = Vector2(460, 0)
	_controls_panel.offset_left = -230
	_controls_panel.offset_right = 230
	_controls_panel.offset_top = -165
	_controls_panel.offset_bottom = 165

	var style := StyleBoxFlat.new()
	style.bg_color = Color("#181B26", 0.98)
	style.border_color = Color("#7CF5FF")
	style.set_border_width_all(3)
	style.set_corner_radius_all(10)
	style.set_content_margin_all(22)
	_controls_panel.add_theme_stylebox_override("panel", style)
	add_child(_controls_panel)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 10)
	_controls_panel.add_child(vbox)

	var header := Label.new()
	header.text = "SYSTEM CONTROLS"
	header.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	header.modulate = Color("#FFC93C")
	header.add_theme_font_size_override("font_size", 20)
	vbox.add_child(header)

	var lines: Array[String] = [
		"• Left / Right Arrow  —  Move Patch",
		"• Spacebar  —  Jump",
		"• Shift  —  Debug Dash (Brief Invulnerability)",
		"• [A]  —  Cursor Slash (4 Random Code Styles)",
		"• [S]  —  Debug Nova (Heavy AoE Burst)",
		"• [E]  —  Talk to Elder Root / Open Byte's Shop",
		"• [Esc]  —  Pause Game",
	]
	for line in lines:
		var lbl := Label.new()
		lbl.text = line
		lbl.add_theme_font_size_override("font_size", 15)
		vbox.add_child(lbl)

	_controls_close_btn = _create_menu_button("GOT IT", Color("#7CF5FF"), false)
	_controls_close_btn.custom_minimum_size = Vector2(0, 42)
	_controls_close_btn.pressed.connect(_close_controls_popup)
	vbox.add_child(_controls_close_btn)

func _play_boot_sequence() -> void:
	_title_label.modulate.a = 0.0
	_desc_label.modulate.a = 0.0
	_progress_label.modulate.a = 0.0
	for btn in _menu_buttons:
		btn.modulate.a = 0.0

	var tween := create_tween()
	tween.tween_method(
		func(v: float) -> void: _status_label.text = _status_text.substr(0, int(v)),
		0.0,
		float(_status_text.length()),
		0.36
	)
	tween.tween_callback(_trigger_title_glitch)
	tween.tween_property(_title_label, "modulate:a", 1.0, 0.22)
	tween.parallel().tween_property(_desc_label, "modulate:a", 1.0, 0.28)
	tween.parallel().tween_property(_progress_label, "modulate:a", 1.0, 0.28)

	for btn in _menu_buttons:
		tween.tween_property(btn, "modulate:a", 1.0, 0.10)

	tween.tween_callback(func() -> void:
		_boot_finished = true
		if not _menu_buttons.is_empty():
			_menu_buttons[0].grab_focus()
	)

func _update_glitch_timer(delta: float) -> void:
	if not _boot_finished or _is_transitioning:
		return
	_glitch_timer -= delta
	if _glitch_timer <= 0.0:
		_glitch_timer = randf_range(2.6, 5.4)
		_trigger_title_glitch()

func _trigger_title_glitch() -> void:
	if _is_transitioning:
		return

	var shift: float = randf_range(4.0, 8.0)
	_title_ghost_cyan.visible = true
	_title_ghost_pink.visible = true
	_title_ghost_cyan.position = Vector2(-shift, randf_range(-2.0, 2.0))
	_title_ghost_pink.position = Vector2(shift, randf_range(-2.0, 2.0))

	if _boot_finished:
		_status_label.text = _scramble_text(_status_text, 3)

	var tween := create_tween()
	tween.tween_interval(0.07)
	tween.tween_callback(func() -> void:
		_title_ghost_cyan.position = Vector2(shift * 0.5, 0.0)
		_title_ghost_pink.position = Vector2(-shift * 0.5, 0.0)
	)
	tween.tween_interval(0.05)
	tween.tween_callback(func() -> void:
		_title_ghost_cyan.visible = false
		_title_ghost_pink.visible = false
		if not _is_transitioning and _boot_finished:
			_status_label.text = _status_text
	)

func _scramble_text(source: String, count: int) -> String:
	var result: String = source
	for i in count:
		var idx: int = randi_range(2, source.length() - 3)
		var ch: String = GLITCH_CHARS[randi() % GLITCH_CHARS.length()]
		result = result.substr(0, idx) + ch + result.substr(idx + 1)
	return result

func _build_crt_overlay() -> void:
	var crt_layer := CanvasLayer.new()
	crt_layer.layer = 20
	add_child(crt_layer)

	_crt_overlay = Control.new()
	_crt_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	_crt_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	crt_layer.add_child(_crt_overlay)

	var scan_img := Image.create_empty(2, 4, false, Image.FORMAT_RGBA8)
	for x in 2:
		scan_img.set_pixel(x, 0, Color(0, 0, 0, 0.0))
		scan_img.set_pixel(x, 1, Color(0, 0, 0, 0.0))
		scan_img.set_pixel(x, 2, Color(0, 0, 0, 0.13))
		scan_img.set_pixel(x, 3, Color(0, 0, 0, 0.06))

	var scanlines := TextureRect.new()
	scanlines.set_anchors_preset(Control.PRESET_FULL_RECT)
	scanlines.mouse_filter = Control.MOUSE_FILTER_IGNORE
	scanlines.texture = ImageTexture.create_from_image(scan_img)
	scanlines.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	scanlines.stretch_mode = TextureRect.STRETCH_TILE
	_crt_overlay.add_child(scanlines)

	var vw: int = 96
	var vh: int = 54
	var vig_img := Image.create_empty(vw, vh, false, Image.FORMAT_RGBA8)
	for y in vh:
		for x in vw:
			var nx: float = (float(x) / float(vw - 1)) * 2.0 - 1.0
			var ny: float = (float(y) / float(vh - 1)) * 2.0 - 1.0
			var dist: float = sqrt(nx * nx + ny * ny)
			var alpha: float = clamp((dist - 0.58) / 0.85, 0.0, 1.0)
			alpha = alpha * alpha * 0.45
			vig_img.set_pixel(x, y, Color(0.02, 0.03, 0.06, alpha))

	var vignette := TextureRect.new()
	vignette.set_anchors_preset(Control.PRESET_FULL_RECT)
	vignette.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vignette.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	vignette.texture = ImageTexture.create_from_image(vig_img)
	vignette.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	vignette.stretch_mode = TextureRect.STRETCH_SCALE
	_crt_overlay.add_child(vignette)

func _build_transition_layer() -> void:
	_transition_layer = CanvasLayer.new()
	_transition_layer.layer = 50
	add_child(_transition_layer)

# ==============================================================================
# 6. BUTTON HANDLERS & SEAMLESS LAUNCH TRANSITION
# ==============================================================================
func _on_start_pressed() -> void:
	if _is_transitioning:
		return
	var target_num: int = _get_continue_sector_num()
	var target_path: String = game_scene_path
	if target_num >= 1 and target_num <= SECTORS.size():
		target_path = str(SECTORS[target_num - 1]["path"])
	_launch_scene(target_path, target_num)

func _launch_scene(scene_path: String, sector_num: int) -> void:
	
	if _is_transitioning:
		return
	_is_transitioning = true
	AudioManager.stop_bgm(0.35)
	_runner_launching = true
	_runner_is_grounded = false

	for btn in _menu_buttons:
		btn.disabled = true
	for btn in _sector_card_buttons:
		if is_instance_valid(btn):
			btn.disabled = true

	for item in _bonus_pickups:
		var n: Node2D = item["node"]
		if is_instance_valid(n):
			n.queue_free()
	_bonus_pickups.clear()

	_status_label.modulate = Color("#2EC4B6")
	_status_label.text = "[ DEPLOYING TO SECTOR 0%d... ]" % sector_num

	# Launch Patch into a dive off the bottom bus
	if _patch_runner != null:
		_runner_vy = min(_runner_vy, -300.0)
		_spawn_runner_sparks(_patch_runner.position, 8, _bonus_bits > 0)

	var ui_tw := create_tween().set_parallel(true)
	ui_tw.tween_property(_menu_center, "modulate:a", 0.0, 0.24)
	if _bonus_hud_label != null:
		ui_tw.tween_property(_bonus_hud_label, "modulate:a", 0.0, 0.20)

	await get_tree().create_timer(0.24).timeout
	
	var game_state := get_node_or_null("/root/GameState")
	if game_state != null and game_state.has_method("prepare_sector_launch"):
		game_state.prepare_sector_launch(sector_num)
	if game_state != null and game_state.has_method("transition_to_scene"):
		var bonus_to_send: int = 0 if (bool(game_state.get("menu_bonus_claimed")) or bool(game_state.get("is_replay_run"))) else _bonus_bits
		game_state.transition_to_scene(scene_path, bonus_to_send, true)
		return

	# Fallback if GameState autoload has not been registered yet
	var fade := ColorRect.new()
	fade.set_anchors_preset(Control.PRESET_FULL_RECT)
	fade.color = Color("#0B0E17", 0.0)
	_transition_layer.add_child(fade)
	var fallback_tw := create_tween()
	fallback_tw.tween_property(fade, "color:a", 1.0, 0.25)
	fallback_tw.tween_callback(func() -> void:
		get_tree().change_scene_to_file(scene_path)
	)

func _on_controls_pressed() -> void:
	if _is_transitioning:
		return
	_controls_panel.visible = true
	_controls_panel.modulate.a = 0.0
	var tween := create_tween()
	tween.tween_property(_controls_panel, "modulate:a", 1.0, 0.14)
	_controls_close_btn.grab_focus()

func _close_controls_popup() -> void:
	_controls_panel.visible = false
	if _controls_btn:
		_controls_btn.grab_focus()
func _build_audio_popup() -> void:
	_audio_overlay = Control.new()
	_audio_overlay.visible = false
	_audio_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	_audio_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_audio_overlay)

	var dim := ColorRect.new()
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.color = Color("#050811", 0.72)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	_audio_overlay.add_child(dim)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	_audio_overlay.add_child(center)

	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(460, 0)
	var style := StyleBoxFlat.new()
	style.bg_color = Color("#181B26", 0.98)
	style.border_color = Color("#7CF5FF")
	style.set_border_width_all(3)
	style.set_corner_radius_all(10)
	style.set_content_margin_all(22)
	panel.add_theme_stylebox_override("panel", style)
	center.add_child(panel)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 12)
	panel.add_child(vbox)

	var header := Label.new()
	header.text = "AUDIO SETTINGS"
	header.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	header.modulate = Color("#FFC93C")
	header.add_theme_font_size_override("font_size", 20)
	vbox.add_child(header)

	var sub := Label.new()
	sub.text = "Saved automatically (unaffected by Reset Save)"
	sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	sub.modulate = Color("#94A3B8")
	sub.add_theme_font_size_override("font_size", 12)
	vbox.add_child(sub)

	var buses: Array[Dictionary] = [
		{"id": "Master", "label": "MASTER"},
		{"id": "BGM", "label": "BGM"},
		{"id": "SFX", "label": "SFX"},
	]

	for entry in buses:
		var bus_name: String = str(entry["id"])
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 12)
		vbox.add_child(row)

		var name_lbl := Label.new()
		name_lbl.text = str(entry["label"])
		name_lbl.custom_minimum_size = Vector2(74, 0)
		name_lbl.modulate = Color("#7CF5FF")
		name_lbl.add_theme_font_size_override("font_size", 15)
		row.add_child(name_lbl)

		var slider := HSlider.new()
		slider.min_value = 0.0
		slider.max_value = 1.0
		slider.step = 0.05
		slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		var track := StyleBoxFlat.new()
		track.bg_color = Color("#0F172A")
		track.border_color = Color("#334155")
		track.set_border_width_all(1)
		track.set_corner_radius_all(3)
		track.content_margin_top = 5
		track.content_margin_bottom = 5
		var fill := StyleBoxFlat.new()
		fill.bg_color = Color("#2EC4B6")
		fill.set_corner_radius_all(3)
		var fill_hi := fill.duplicate() as StyleBoxFlat
		fill_hi.bg_color = Color("#7CF5FF")
		slider.add_theme_stylebox_override("slider", track)
		slider.add_theme_stylebox_override("grabber_area", fill)
		slider.add_theme_stylebox_override("grabber_area_highlight", fill_hi)
		slider.value_changed.connect(func(val: float) -> void:
			if _syncing_audio_ui:
				return
			var am := get_node_or_null("/root/AudioManager")
			if am == null:
				return
			if val > 0.001 and am.is_bus_muted(bus_name):
				am.set_bus_muted(bus_name, false)
			am.set_bus_volume(bus_name, val)
		)
		row.add_child(slider)

		var pct_lbl := Label.new()
		pct_lbl.custom_minimum_size = Vector2(48, 0)
		pct_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		pct_lbl.add_theme_font_size_override("font_size", 14)
		row.add_child(pct_lbl)

		var mute_btn := Button.new()
		mute_btn.custom_minimum_size = Vector2(72, 30)
		mute_btn.focus_mode = Control.FOCUS_NONE
		mute_btn.add_theme_font_size_override("font_size", 12)
		var btn_style := StyleBoxFlat.new()
		btn_style.bg_color = Color("#1E2333")
		btn_style.border_color = Color("#3A86FF")
		btn_style.set_border_width_all(2)
		btn_style.set_corner_radius_all(5)
		mute_btn.add_theme_stylebox_override("normal", btn_style)
		var hover_style := btn_style.duplicate() as StyleBoxFlat
		hover_style.bg_color = Color("#2A3248")
		mute_btn.add_theme_stylebox_override("hover", hover_style)
		mute_btn.pressed.connect(func() -> void:
			var am := get_node_or_null("/root/AudioManager")
			if am == null:
				return
			var cur_muted: bool = am.is_bus_muted(bus_name)
			var cur_vol: float = am.get_bus_volume(bus_name)
			if not cur_muted and cur_vol <= 0.001:
				am.set_bus_volume(bus_name, 0.5)
			else:
				am.set_bus_muted(bus_name, not cur_muted)
		)
		row.add_child(mute_btn)

		_audio_rows[bus_name] = {"slider": slider, "pct": pct_lbl, "mute_btn": mute_btn}

	var spacer := Control.new()
	spacer.custom_minimum_size = Vector2(0, 4)
	vbox.add_child(spacer)

	_audio_close_btn = _create_menu_button("DONE", Color("#7CF5FF"), false)
	_audio_close_btn.custom_minimum_size = Vector2(0, 42)
	_audio_close_btn.pressed.connect(_close_audio_popup)
	vbox.add_child(_audio_close_btn)


func _on_audio_pressed() -> void:
	if _is_transitioning:
		return
	_sync_audio_ui()
	_audio_overlay.visible = true
	_audio_overlay.modulate.a = 0.0
	var tw := create_tween()
	tw.tween_property(_audio_overlay, "modulate:a", 1.0, 0.14)
	_audio_close_btn.grab_focus()


func _close_audio_popup() -> void:
	_audio_overlay.visible = false
	if _audio_btn:
		_audio_btn.grab_focus()


func _sync_audio_ui() -> void:
	var am := get_node_or_null("/root/AudioManager")
	if am == null or _audio_rows.is_empty():
		return
	_syncing_audio_ui = true
	for bus_name in _audio_rows.keys():
		var row: Dictionary = _audio_rows[bus_name]
		var slider: HSlider = row["slider"]
		var pct_lbl: Label = row["pct"]
		var mute_btn: Button = row["mute_btn"]
		var vol: float = am.get_bus_volume(bus_name)
		var muted: bool = am.is_bus_muted(bus_name) or vol <= 0.001

		slider.set_value_no_signal(vol)
		pct_lbl.text = "MUTE" if muted else "%d%%" % int(round(vol * 100.0))
		pct_lbl.modulate = Color("#FF5D5D") if muted else Color("#E2E8F0")

		mute_btn.text = "MUTED" if muted else "ON"
		mute_btn.add_theme_color_override("font_color", Color("#FF5D5D") if muted else Color("#7CF5FF"))
		var sb := mute_btn.get_theme_stylebox("normal") as StyleBoxFlat
		if sb != null:
			sb.border_color = Color("#FF5D5D") if muted else Color("#3A86FF")
	_syncing_audio_ui = false
	
func _on_quit_pressed() -> void:
	if _is_transitioning:
		return
	get_tree().quit()

# ==============================================================================
# 7. HELPERS
# ==============================================================================
func _make_circle_points(radius: float, sides: int) -> PackedVector2Array:
	var pts := PackedVector2Array()
	for i in sides:
		var a: float = TAU * float(i) / float(sides)
		pts.append(Vector2(cos(a), sin(a)) * radius)
	return pts
