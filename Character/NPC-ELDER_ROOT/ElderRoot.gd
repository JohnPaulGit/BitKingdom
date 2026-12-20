extends Node2D

const ELDER_PORTRAIT_PATH: String = "res://Assets/ElderRoot_Frames.svg"

# ==============================================================================
# 1. TUNABLE SETTINGS (Edit these in Godot's Inspector panel)
# ==============================================================================
@export var npc_name: String = "ELDER ROOT"
@export var topic_badge: String = "GUIDE"
@export_multiline var dialogue_lines: Array[String] = [
	"Welcome to Boot Meadow, Patch! Lord Glitch's corruption is spreading fast.",
	"Use [J] Cursor Slash to patch the Glitch Bugs, or [Shift] to Dash through attacks.",
	"Find Skill Modules in deeper sectors, and spend Bits with Byte!"
]
@export var auto_open_once: bool = false
@export var lock_player_during_dialogue: bool = true
@export var chars_per_second: float = 48.0

# Highlighted tokens rendered as bright keycaps inside the dialogue box
const KEYCAP_TOKENS: Array[String] = [
	"[←]", "[→]", "[↑]", "[← / →]", "[Left/Right]", "[A]", "[D]", "[A/D]", "[A / D]",
	"[W]", "[W/↑]", "[Space]", "[W/Space]", "[W / Space]", "[W / ↑ / Space]", "[Shift]",
	"[J]", "[K]", "[L]", "[J/K/L]", "[S]", "[E]", "[Esc]", "[1]", "[2]", "[3]",
]

# ==============================================================================
# 2. NODE REFERENCES & LIVE STATE
# ==============================================================================
@onready var sprite: AnimatedSprite2D = $AnimatedSprite2D
@onready var interact_zone: Area2D = $InteractZone

var _patch: Node2D = null
var _locked_patch: Node2D = null
var _waiting_for_drop_in: bool = false
var _player_in_range: bool = false
var _is_talking: bool = false
var _auto_opened: bool = false
var _line_index: int = 0
var _is_typing: bool = false
var _type_tween: Tween = null
var _blip_timer: float = 0.0
var _prompt_tween: Tween = null
var _keycap_regex: RegEx = RegEx.new()

var _prompt_panel: PanelContainer
var _dialogue_layer: CanvasLayer
var _root_overlay: Control
var _dim_rect: ColorRect
var _dialogue_frame: PanelContainer
var _name_label: Label
var _topic_label: Label
var _counter_label: Label
var _dots_hbox: HBoxContainer
var _text_label: RichTextLabel
var _action_pill_label: Label
var _action_pill_panel: PanelContainer


# ==============================================================================
# 3. BUILT-IN GODOT LOOP
# ==============================================================================
func _ready() -> void:
	_keycap_regex.compile("\\[[^\\[\\]]+\\]")
	sprite.play(&"Idle")
	_build_prompt()
	_build_dialogue_box()

	interact_zone.body_entered.connect(_on_body_entered)
	interact_zone.body_exited.connect(_on_body_exited)


func _exit_tree() -> void:
	_disconnect_drop_in_wait()
	_unlock_patch()


func _process(delta: float) -> void:
	if _is_talking and _is_typing:
		_blip_timer -= delta
		if _blip_timer <= 0.0:
			_blip_timer = 0.065
			AudioManager.play_sfx("dialogue_blip", -6.0, randf_range(0.95, 1.08), 0.03)


func _input(event: InputEvent) -> void:
	if not _player_in_range and not _is_talking:
		return

	if event is InputEventKey and event.pressed and not event.echo:
		if event.physical_keycode == KEY_E:
			_advance_dialogue()
			get_viewport().set_input_as_handled()
		elif _is_talking and event.physical_keycode == KEY_SPACE:
			_advance_dialogue()
			get_viewport().set_input_as_handled()
		elif _is_talking and event.physical_keycode == KEY_ESCAPE:
			_close_dialogue()
			get_viewport().set_input_as_handled()
		elif _is_talking and event.physical_keycode in [KEY_A, KEY_S, KEY_D, KEY_W, KEY_LEFT, KEY_RIGHT, KEY_UP, KEY_DOWN, KEY_J, KEY_K, KEY_L, KEY_SHIFT]:
			get_viewport().set_input_as_handled()


# ==============================================================================
# 4. INTERACTION & DIALOGUE FLOW
# ==============================================================================
func _advance_dialogue() -> void:
	if dialogue_lines.is_empty():
		return

	if not _is_talking:
		_is_talking = true
		_line_index = 0
		_set_prompt_visible(false)
		_root_overlay.visible = true
		_lock_patch()
		_animate_open()
		_show_current_line()
		return

	if _is_typing:
		_finish_typing_now()
		return

	_line_index += 1
	if _line_index >= dialogue_lines.size():
		_close_dialogue()
	else:
		_show_current_line()


func _show_current_line() -> void:
	AudioManager.play_sfx("dialogue_blip", -2.5, 1.0, 0.06)
	_name_label.text = npc_name.to_upper()
	_topic_label.text = topic_badge.to_upper()
	_counter_label.text = "%d / %d" % [_line_index + 1, dialogue_lines.size()]
	_refresh_progress_dots()

	var is_last: bool = _line_index == dialogue_lines.size() - 1
	_action_pill_label.text = "[E] CLOSE" if is_last else "[E] NEXT  ▸"

	var line: String = dialogue_lines[_line_index]
	_set_dialogue_text(line)
	_text_label.visible_ratio = 0.0

	if _type_tween != null and _type_tween.is_valid():
		_type_tween.kill()

	var plain_len: int = max(line.length(), 1)
	var duration: float = clampf(float(plain_len) / max(chars_per_second, 12.0), 0.25, 2.2)

	_is_typing = true
	_blip_timer = 0.0
	_action_pill_panel.modulate.a = 0.45

	_type_tween = create_tween()
	_type_tween.tween_property(_text_label, "visible_ratio", 1.0, duration)
	_type_tween.tween_callback(func() -> void:
		_is_typing = false
		_action_pill_panel.modulate.a = 1.0
	)


func _finish_typing_now() -> void:
	if _type_tween != null and _type_tween.is_valid():
		_type_tween.kill()
	_text_label.visible_ratio = 1.0
	_is_typing = false
	_action_pill_panel.modulate.a = 1.0


func _close_dialogue() -> void:
	if _type_tween != null and _type_tween.is_valid():
		_type_tween.kill()
	_is_typing = false
	_is_talking = false
	_line_index = 0
	_root_overlay.visible = false
	_unlock_patch()
	_set_prompt_visible(_player_in_range)


func _animate_open() -> void:
	_dim_rect.modulate.a = 0.0
	_dialogue_frame.modulate.a = 0.0
	_dialogue_frame.position.y += 18.0
	var tw := create_tween().set_parallel(true)
	tw.tween_property(_dim_rect, "modulate:a", 1.0, 0.16)
	tw.tween_property(_dialogue_frame, "modulate:a", 1.0, 0.18)
	tw.tween_property(_dialogue_frame, "position:y", _dialogue_frame.position.y - 18.0, 0.20)\
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


func _set_dialogue_text(raw: String) -> void:
	_text_label.clear()
	var cursor: int = 0
	for m in _keycap_regex.search_all(raw):
		var start: int = m.get_start()
		var token: String = m.get_string()
		if start > cursor:
			_text_label.add_text(raw.substr(cursor, start - cursor))
		if token in KEYCAP_TOKENS:
			_text_label.push_bold()
			_text_label.push_color(Color("#FFC93C"))
			_text_label.add_text(token)
			_text_label.pop()
			_text_label.pop()
		else:
			_text_label.add_text(token)
		cursor = m.get_end()
	if cursor < raw.length():
		_text_label.add_text(raw.substr(cursor))


func _lock_patch() -> void:
	if not lock_player_during_dialogue or _patch == null or not is_instance_valid(_patch):
		return
	if _patch.has_method("set_controls_locked"):
		_locked_patch = _patch
		_locked_patch.set_controls_locked(true)


func _unlock_patch() -> void:
	if _locked_patch != null and is_instance_valid(_locked_patch):
		if _locked_patch.has_method("set_controls_locked"):
			_locked_patch.set_controls_locked(false)
	_locked_patch = null


func _on_body_entered(body: Node2D) -> void:
	if body.name != "Patch":
		return
	_patch = body
	_player_in_range = true

	if auto_open_once and not _auto_opened and not _is_talking:
		if body.get("is_dead") == true:
			_set_prompt_visible(true)
			return
		if body.get("is_dropping_in") == true and body.has_signal("drop_in_landed"):
			_waiting_for_drop_in = true
			if not body.drop_in_landed.is_connected(_on_patch_drop_in_landed):
				body.drop_in_landed.connect(_on_patch_drop_in_landed)
			return
		_auto_opened = true
		_advance_dialogue()
		return

	if not _is_talking:
		_set_prompt_visible(true)


func _on_patch_drop_in_landed() -> void:
	_disconnect_drop_in_wait()
	if _player_in_range and auto_open_once and not _auto_opened and not _is_talking:
		if _patch != null and is_instance_valid(_patch) and _patch.get("is_dead") != true:
			_auto_opened = true
			_advance_dialogue()


func _disconnect_drop_in_wait() -> void:
	if _waiting_for_drop_in and _patch != null and is_instance_valid(_patch):
		if _patch.has_signal("drop_in_landed") and _patch.drop_in_landed.is_connected(_on_patch_drop_in_landed):
			_patch.drop_in_landed.disconnect(_on_patch_drop_in_landed)
	_waiting_for_drop_in = false


func _on_body_exited(body: Node2D) -> void:
	if body.name != "Patch":
		return
	_player_in_range = false
	_disconnect_drop_in_wait()
	_set_prompt_visible(false)
	if _is_talking:
		_close_dialogue()


func _set_prompt_visible(show_prompt: bool) -> void:
	_prompt_panel.visible = show_prompt
	if _prompt_tween != null and _prompt_tween.is_valid():
		_prompt_tween.kill()
	if show_prompt:
		_prompt_panel.position.y = -114.0
		_prompt_tween = create_tween().set_loops()
		_prompt_tween.tween_property(_prompt_panel, "position:y", -122.0, 0.55).set_trans(Tween.TRANS_SINE)
		_prompt_tween.tween_property(_prompt_panel, "position:y", -112.0, 0.55).set_trans(Tween.TRANS_SINE)


# ==============================================================================
# 5. HIGH-VISIBILITY UI BUILDERS
# ==============================================================================
func _build_prompt() -> void:
	_prompt_panel = PanelContainer.new()
	_prompt_panel.position = Vector2(-46.0, -114.0)
	_prompt_panel.z_index = 12
	_prompt_panel.visible = false

	var ps := StyleBoxFlat.new()
	ps.bg_color = Color("#101624", 0.94)
	ps.border_color = Color("#7CF5FF")
	ps.set_border_width_all(2)
	ps.set_corner_radius_all(8)
	ps.content_margin_left = 10
	ps.content_margin_right = 10
	ps.content_margin_top = 4
	ps.content_margin_bottom = 4
	_prompt_panel.add_theme_stylebox_override("panel", ps)

	var lbl := Label.new()
	lbl.text = "[E] TALK"
	lbl.add_theme_font_size_override("font_size", 14)
	lbl.add_theme_color_override("font_color", Color("#FFC93C"))
	_prompt_panel.add_child(lbl)
	add_child(_prompt_panel)


func _build_dialogue_box() -> void:
	_dialogue_layer = CanvasLayer.new()
	_dialogue_layer.layer = 12
	add_child(_dialogue_layer)

	_root_overlay = Control.new()
	_root_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root_overlay.visible = false
	_dialogue_layer.add_child(_root_overlay)

	# Subtle bottom screen scrim so dialogue stands out against bright tiles
	_dim_rect = ColorRect.new()
	_dim_rect.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	_dim_rect.offset_top = -250.0
	_dim_rect.offset_bottom = 0.0
	_dim_rect.color = Color("#070A12", 0.62)
	_dim_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root_overlay.add_child(_dim_rect)

	# Main framed dialogue panel
	_dialogue_frame = PanelContainer.new()
	_dialogue_frame.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	_dialogue_frame.offset_left = 72.0
	_dialogue_frame.offset_right = -72.0
	_dialogue_frame.offset_top = -208.0
	_dialogue_frame.offset_bottom = -22.0

	var frame_style := StyleBoxFlat.new()
	frame_style.bg_color = Color("#111726", 0.97)
	frame_style.border_color = Color("#2EC4B6")
	frame_style.set_border_width_all(3)
	frame_style.set_corner_radius_all(14)
	frame_style.shadow_color = Color("#000000", 0.65)
	frame_style.shadow_size = 14
	frame_style.shadow_offset = Vector2(0, 6)
	frame_style.content_margin_left = 18
	frame_style.content_margin_right = 20
	frame_style.content_margin_top = 14
	frame_style.content_margin_bottom = 14
	_dialogue_frame.add_theme_stylebox_override("panel", frame_style)
	_root_overlay.add_child(_dialogue_frame)

	var outer_hbox := HBoxContainer.new()
	outer_hbox.add_theme_constant_override("separation", 18)
	_dialogue_frame.add_child(outer_hbox)

	# Portrait frame
	var portrait_box := PanelContainer.new()
	portrait_box.custom_minimum_size = Vector2(124, 124)
	portrait_box.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var port_style := StyleBoxFlat.new()
	port_style.bg_color = Color("#1A2438")
	port_style.border_color = Color("#7CF5FF")
	port_style.set_border_width_all(2)
	port_style.set_corner_radius_all(10)
	port_style.set_content_margin_all(6)
	portrait_box.add_theme_stylebox_override("panel", port_style)
	outer_hbox.add_child(portrait_box)

	if ResourceLoader.exists(ELDER_PORTRAIT_PATH):
		var tr := TextureRect.new()
		tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		var atlas := AtlasTexture.new()
		atlas.atlas = load(ELDER_PORTRAIT_PATH) as Texture2D
		atlas.region = Rect2(0, 0, 512, 512)
		tr.texture = atlas
		portrait_box.add_child(tr)

	# Right column: header + rich body + bottom controls bar
	var right_vbox := VBoxContainer.new()
	right_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right_vbox.add_theme_constant_override("separation", 10)
	outer_hbox.add_child(right_vbox)

	# Header bar
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 10)
	right_vbox.add_child(header)

	_name_label = Label.new()
	_name_label.add_theme_font_size_override("font_size", 20)
	_name_label.add_theme_color_override("font_color", Color("#7CF5FF"))
	header.add_child(_name_label)

	var topic_pill := PanelContainer.new()
	var tp_style := StyleBoxFlat.new()
	tp_style.bg_color = Color("#1C3B3A")
	tp_style.border_color = Color("#2EC4B6")
	tp_style.set_border_width_all(1)
	tp_style.set_corner_radius_all(6)
	tp_style.content_margin_left = 10
	tp_style.content_margin_right = 10
	tp_style.content_margin_top = 2
	tp_style.content_margin_bottom = 2
	topic_pill.add_theme_stylebox_override("panel", tp_style)
	header.add_child(topic_pill)

	_topic_label = Label.new()
	_topic_label.add_theme_font_size_override("font_size", 13)
	_topic_label.add_theme_color_override("font_color", Color("#FFC93C"))
	topic_pill.add_child(_topic_label)

	var header_spacer := Control.new()
	header_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(header_spacer)

	_counter_label = Label.new()
	_counter_label.add_theme_font_size_override("font_size", 14)
	_counter_label.add_theme_color_override("font_color", Color("#9CB3C9"))
	header.add_child(_counter_label)

	# Thin accent divider
	var div := ColorRect.new()
	div.custom_minimum_size = Vector2(0, 2)
	div.color = Color("#2EC4B6", 0.45)
	right_vbox.add_child(div)

	# Rich body text
	_text_label = RichTextLabel.new()
	_text_label.bbcode_enabled = false
	_text_label.fit_content = false
	_text_label.scroll_active = false
	_text_label.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_text_label.add_theme_font_size_override("normal_font_size", 19)
	_text_label.add_theme_font_size_override("bold_font_size", 19)
	_text_label.add_theme_color_override("default_color", Color("#F1F5F9"))
	right_vbox.add_child(_text_label)

	# Footer bar (dots on left, [E] NEXT pill on right)
	var footer := HBoxContainer.new()
	footer.alignment = BoxContainer.ALIGNMENT_CENTER
	right_vbox.add_child(footer)

	_dots_hbox = HBoxContainer.new()
	_dots_hbox.add_theme_constant_override("separation", 6)
	footer.add_child(_dots_hbox)

	var footer_spacer := Control.new()
	footer_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	footer.add_child(footer_spacer)

	var esc_hint := Label.new()
	esc_hint.text = "[Esc] Skip   "
	esc_hint.add_theme_font_size_override("font_size", 13)
	esc_hint.add_theme_color_override("font_color", Color("#7C8FA6"))
	footer.add_child(esc_hint)

	_action_pill_panel = PanelContainer.new()
	var ap_style := StyleBoxFlat.new()
	ap_style.bg_color = Color("#FFC93C")
	ap_style.set_corner_radius_all(6)
	ap_style.content_margin_left = 12
	ap_style.content_margin_right = 12
	ap_style.content_margin_top = 4
	ap_style.content_margin_bottom = 4
	_action_pill_panel.add_theme_stylebox_override("panel", ap_style)
	footer.add_child(_action_pill_panel)

	_action_pill_label = Label.new()
	_action_pill_label.add_theme_font_size_override("font_size", 14)
	_action_pill_label.add_theme_color_override("font_color", Color("#111726"))
	_action_pill_panel.add_child(_action_pill_label)


func _refresh_progress_dots() -> void:
	for c in _dots_hbox.get_children():
		c.queue_free()
	for i in dialogue_lines.size():
		var dot := ColorRect.new()
		dot.custom_minimum_size = Vector2(20 if i == _line_index else 8, 6)
		dot.color = Color("#FFC93C") if i == _line_index else Color("#3B4C66")
		_dots_hbox.add_child(dot)
