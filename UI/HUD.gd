extends CanvasLayer

@export var patch_path: NodePath = ^"../Patch"
@export var main_menu_path: String = "res://UI/MainMenu.tscn"

var _patch: CharacterBody2D
var _hp_row: HBoxContainer
var _coins_label: Label
var _slash_label: Label
var _bolt_label: Label
var _nova_label: Label
var _pause_btn: Button

var _slash_left: float = 0.0
var _bolt_left: float = 0.0
var _nova_left: float = 0.0
var _has_bolt: bool = false
var _has_nova: bool = false

var _overlay_box: CenterContainer
var _overlay_title: Label
var _resume_btn: Button

var _audio_section: VBoxContainer
var _audio_rows: Dictionary = {}
var _syncing_audio_ui: bool = false

# --- Skill Unlock Toast UI ---
var _unlock_banner: PanelContainer
var _unlock_banner_style: StyleBoxFlat
var _unlock_title: Label
var _unlock_desc: Label
var _unlock_tween: Tween

# --- Boss HP Bar UI ---
var _boss_container: Control
var _boss_panel_style: StyleBoxFlat
var _boss_name_label: Label
var _boss_phase_label: Label
var _boss_hp_text: Label
var _boss_lag_fill: ColorRect
var _boss_hp_fill: ColorRect
var _boss_max_hp: int = 1
var _boss_lag_tween: Tween

# --- Victory Screen UI ---
const VICTORY_TITLE_TEXT: String = "BIT KINGDOM RESTORED!"

var _victory_box: Control
var _victory_backdrop: ColorRect
var _victory_flash_bar: ColorRect
var _victory_fx_layer: Control
var _victory_panel: PanelContainer
var _victory_ghost_cyan: Label
var _victory_ghost_pink: Label
var _victory_emblem_outer: ColorRect
var _victory_emblem_inner: ColorRect
var _victory_rank_pill: PanelContainer
var _victory_rank_label: Label
var _victory_stat_tiles: Array[Control] = []
var _victory_time_val: Label
var _victory_sectors_val: Label
var _victory_sector_pips: Array[ColorRect] = []
var _victory_bits_val: Label
var _victory_upgrades_val: Label
var _victory_btn_row: HBoxContainer
var _victory_rematch_btn: Button
var _victory_menu_btn: Button
var _victory_shown: bool = false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_build_ui()
	_build_unlock_banner()
	_build_overlay()
	_build_boss_bar()
	_build_victory_screen()

	_patch = get_node_or_null(patch_path)
	if _patch:
		_patch.health_changed.connect(_on_health_changed)
		_patch.coins_changed.connect(_on_coins_changed)
		_patch.skill_used.connect(_on_skill_used)
		_patch.died.connect(_on_patch_died)
		if _patch.has_signal("skills_unlocked_changed"):
			_patch.skills_unlocked_changed.connect(_on_skills_unlocked_changed)
		_on_health_changed(_patch.hp, _patch.max_hp)
		_on_coins_changed(_patch.coins)
		_on_skills_unlocked_changed(bool(_patch.get("has_data_bolt")), bool(_patch.get("has_debug_nova")))

	var am := get_node_or_null("/root/AudioManager")
	if am != null and am.has_signal("settings_changed"):
		am.settings_changed.connect(_sync_audio_ui)
	_sync_audio_ui()


func _process(delta: float) -> void:
	if get_tree().paused:
		return
	_slash_left = max(_slash_left - delta, 0.0)
	_bolt_left = max(_bolt_left - delta, 0.0)
	_nova_left = max(_nova_left - delta, 0.0)

	_slash_label.text = "[A] Slash: READY" if _slash_left <= 0.0 else "[A] Slash: %.1fs" % _slash_left

	if _has_bolt:
		_bolt_label.text = "[S] Data Bolt: READY" if _bolt_left <= 0.0 else "[S] Data Bolt: %.1fs" % _bolt_left
		_bolt_label.modulate = Color("#2EC4B6") if _bolt_left <= 0.0 else Color("#64748B")
	else:
		_bolt_label.text = "[S] Data Bolt: LOCKED"
		_bolt_label.modulate = Color("#475569")

	if _has_nova:
		_nova_label.text = "[D] ULT Nova: READY" if _nova_left <= 0.0 else "[D] ULT Nova: %.1fs" % _nova_left
		_nova_label.modulate = Color("#FFC93C") if _nova_left <= 0.0 else Color("#926B24")
	else:
		_nova_label.text = "[D] ULT Nova: LOCKED"
		_nova_label.modulate = Color("#475569")


func _unhandled_input(event: InputEvent) -> void:
	if _victory_shown:
		return
	if event is InputEventKey and event.pressed and not event.echo:
		if event.physical_keycode == KEY_ESCAPE and _patch and not _patch.is_dead:
			_toggle_pause()
			get_viewport().set_input_as_handled()


func _toggle_pause() -> void:
	if _victory_shown:
		return
	var paused: bool = not get_tree().paused
	get_tree().paused = paused
	AudioManager.play_sfx("ui_click", -3.0, 1.0, 0.03)
	_overlay_title.text = "SYSTEM PAUSED"
	_overlay_title.modulate = Color("#7CF5FF")
	_resume_btn.visible = true
	if _audio_section != null:
		_audio_section.visible = true
	if paused:
		_sync_audio_ui()
	_overlay_box.visible = paused


func _on_patch_died() -> void:
	if _victory_shown:
		return
	await get_tree().create_timer(1.1).timeout
	if _victory_shown or not is_instance_valid(self) or not is_inside_tree():
		return
	get_tree().paused = true
	AudioManager.stop_bgm(0.45)
	_overlay_title.text = "CRITICAL ERROR: PATCH OFFLINE"
	_overlay_title.modulate = Color("#FF5D5D")
	_resume_btn.visible = false
	if _audio_section != null:
		_audio_section.visible = false
	_overlay_box.visible = true


# ==============================================================================
# 1. PLAYER HUD, SKILL UNLOCK BANNER & PAUSE / GAME OVER OVERLAY
# ==============================================================================
func _build_audio_controls() -> VBoxContainer:
	var section := VBoxContainer.new()
	section.add_theme_constant_override("separation", 8)

	var divider := ColorRect.new()
	divider.custom_minimum_size = Vector2(0, 2)
	divider.color = Color("#3A86FF", 0.35)
	section.add_child(divider)

	var header := Label.new()
	header.text = "AUDIO SETTINGS"
	header.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	header.modulate = Color("#FFC93C")
	header.add_theme_font_size_override("font_size", 14)
	section.add_child(header)

	var buses: Array[Dictionary] = [
		{"id": "Master", "label": "MASTER"},
		{"id": "BGM", "label": "BGM"},
		{"id": "SFX", "label": "SFX"},
	]

	for entry in buses:
		var bus_name: String = str(entry["id"])
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 10)
		section.add_child(row)

		var name_lbl := Label.new()
		name_lbl.text = str(entry["label"])
		name_lbl.custom_minimum_size = Vector2(68, 0)
		name_lbl.modulate = Color("#7CF5FF")
		name_lbl.add_theme_font_size_override("font_size", 14)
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
		track.content_margin_top = 4
		track.content_margin_bottom = 4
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
		pct_lbl.custom_minimum_size = Vector2(46, 0)
		pct_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		pct_lbl.add_theme_font_size_override("font_size", 13)
		row.add_child(pct_lbl)

		var mute_btn := Button.new()
		mute_btn.custom_minimum_size = Vector2(68, 28)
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

	return section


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


func _build_ui() -> void:
	var box := VBoxContainer.new()
	box.position = Vector2(20, 20)
	add_child(box)

	_hp_row = HBoxContainer.new()
	box.add_child(_hp_row)

	_coins_label = Label.new()
	_coins_label.text = "Bits: 0"
	box.add_child(_coins_label)

	var skills := HBoxContainer.new()
	skills.position = Vector2(20, 88)
	skills.add_theme_constant_override("separation", 18)
	add_child(skills)

	_slash_label = Label.new()
	_slash_label.modulate = Color("#7CF5FF")
	skills.add_child(_slash_label)

	_bolt_label = Label.new()
	_bolt_label.modulate = Color("#475569")
	skills.add_child(_bolt_label)

	_nova_label = Label.new()
	_nova_label.modulate = Color("#475569")
	skills.add_child(_nova_label)

	_pause_btn = Button.new()
	_pause_btn.text = "[ESC] MENU"
	_pause_btn.focus_mode = Control.FOCUS_NONE
	_pause_btn.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	_pause_btn.offset_left = -140.0
	_pause_btn.offset_right = -20.0
	_pause_btn.offset_top = 20.0
	_pause_btn.offset_bottom = 54.0
	_pause_btn.add_theme_color_override("font_color", Color("#7CF5FF"))
	_pause_btn.add_theme_font_size_override("font_size", 14)

	var btn_style := StyleBoxFlat.new()
	btn_style.bg_color = Color("#1E2333", 0.9)
	btn_style.border_color = Color("#3A86FF")
	btn_style.set_border_width_all(2)
	btn_style.set_corner_radius_all(6)
	_pause_btn.add_theme_stylebox_override("normal", btn_style)

	var hover_style := btn_style.duplicate()
	hover_style.border_color = Color("#FFC93C")
	_pause_btn.add_theme_stylebox_override("hover", hover_style)

	_pause_btn.pressed.connect(func() -> void:
		if _patch and not _patch.is_dead and not _victory_shown:
			_toggle_pause()
	)
	add_child(_pause_btn)


func _build_unlock_banner() -> void:
	_unlock_banner = PanelContainer.new()
	_unlock_banner.visible = false
	_unlock_banner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_unlock_banner.anchor_left = 0.5
	_unlock_banner.anchor_right = 0.5
	_unlock_banner.anchor_top = 0.0
	_unlock_banner.anchor_bottom = 0.0
	_unlock_banner.offset_left = -250.0
	_unlock_banner.offset_right = 250.0
	_unlock_banner.offset_top = 74.0
	_unlock_banner.offset_bottom = 148.0

	_unlock_banner_style = StyleBoxFlat.new()
	_unlock_banner_style.bg_color = Color("#121726", 0.95)
	_unlock_banner_style.border_color = Color("#7CF5FF")
	_unlock_banner_style.set_border_width_all(2)
	_unlock_banner_style.set_corner_radius_all(8)
	_unlock_banner_style.set_content_margin_all(12)
	_unlock_banner.add_theme_stylebox_override("panel", _unlock_banner_style)
	add_child(_unlock_banner)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 4)
	_unlock_banner.add_child(vbox)

	_unlock_title = Label.new()
	_unlock_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_unlock_title.add_theme_font_size_override("font_size", 18)
	vbox.add_child(_unlock_title)

	_unlock_desc = Label.new()
	_unlock_desc.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_unlock_desc.modulate = Color("#CBD5E1")
	_unlock_desc.add_theme_font_size_override("font_size", 13)
	vbox.add_child(_unlock_desc)


func show_skill_unlock_banner(title_text: String, desc_text: String, accent: Color) -> void:
	if _unlock_tween != null and _unlock_tween.is_valid():
		_unlock_tween.kill()

	_unlock_title.text = title_text
	_unlock_title.modulate = accent
	_unlock_desc.text = desc_text
	_unlock_banner_style.border_color = accent

	_unlock_banner.visible = true
	_unlock_banner.modulate.a = 0.0
	_unlock_tween = create_tween()
	_unlock_tween.tween_property(_unlock_banner, "modulate:a", 1.0, 0.28)
	_unlock_tween.tween_interval(2.8)
	_unlock_tween.tween_property(_unlock_banner, "modulate:a", 0.0, 0.5)
	_unlock_tween.tween_callback(func() -> void:
		_unlock_banner.visible = false
	)


func _build_overlay() -> void:
	_overlay_box = CenterContainer.new()
	_overlay_box.visible = false
	_overlay_box.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_overlay_box)

	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(420, 0)
	var style := StyleBoxFlat.new()
	style.bg_color = Color("#181B26", 0.96)
	style.border_color = Color("#3A86FF")
	style.set_border_width_all(3)
	style.set_corner_radius_all(10)
	style.set_content_margin_all(22)
	panel.add_theme_stylebox_override("panel", style)
	_overlay_box.add_child(panel)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 12)
	panel.add_child(vbox)

	_overlay_title = Label.new()
	_overlay_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_overlay_title.add_theme_font_size_override("font_size", 22)
	vbox.add_child(_overlay_title)

	_resume_btn = Button.new()
	_resume_btn.text = "RESUME"
	_resume_btn.pressed.connect(_toggle_pause)
	vbox.add_child(_resume_btn)

	var retry_btn := Button.new()
	retry_btn.text = "RETRY"
	retry_btn.pressed.connect(func() -> void:
		get_tree().paused = false
		var gs := get_node_or_null("/root/GameState")
		if gs != null and gs.has_method("rollback_uncommitted"):
			gs.rollback_uncommitted()
		get_tree().reload_current_scene()
	)
	vbox.add_child(retry_btn)

	var menu_btn := Button.new()
	menu_btn.text = "MAIN MENU"
	menu_btn.pressed.connect(_return_to_main_menu)
	vbox.add_child(menu_btn)

	_audio_section = _build_audio_controls()
	vbox.add_child(_audio_section)


# ==============================================================================
# 2. BOSS HP BAR (Bottom-Center)
# ==============================================================================
func _build_boss_bar() -> void:
	_boss_container = Control.new()
	_boss_container.visible = false
	_boss_container.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_boss_container.anchor_left = 0.5
	_boss_container.anchor_right = 0.5
	_boss_container.anchor_top = 1.0
	_boss_container.anchor_bottom = 1.0
	_boss_container.offset_left = -280.0
	_boss_container.offset_right = 280.0
	_boss_container.offset_top = -86.0
	_boss_container.offset_bottom = -18.0
	add_child(_boss_container)

	var panel := PanelContainer.new()
	panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	_boss_panel_style = StyleBoxFlat.new()
	_boss_panel_style.bg_color = Color("#121522", 0.92)
	_boss_panel_style.border_color = Color("#FF3D6E")
	_boss_panel_style.set_border_width_all(2)
	_boss_panel_style.set_corner_radius_all(8)
	_boss_panel_style.set_content_margin_all(10)
	panel.add_theme_stylebox_override("panel", _boss_panel_style)
	_boss_container.add_child(panel)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 6)
	panel.add_child(vbox)

	var header := HBoxContainer.new()
	vbox.add_child(header)

	_boss_name_label = Label.new()
	_boss_name_label.text = "LORD GLITCH"
	_boss_name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_boss_name_label.modulate = Color("#FF3D6E")
	_boss_name_label.add_theme_font_size_override("font_size", 15)
	header.add_child(_boss_name_label)

	_boss_phase_label = Label.new()
	_boss_phase_label.text = "[PHASE I]"
	_boss_phase_label.modulate = Color("#7CF5FF")
	_boss_phase_label.add_theme_font_size_override("font_size", 13)
	header.add_child(_boss_phase_label)

	var bar_bg := Control.new()
	bar_bg.custom_minimum_size = Vector2(0, 20)
	vbox.add_child(bar_bg)

	var track := ColorRect.new()
	track.set_anchors_preset(Control.PRESET_FULL_RECT)
	track.color = Color("#1F2437")
	bar_bg.add_child(track)

	_boss_lag_fill = ColorRect.new()
	_boss_lag_fill.anchor_top = 0.0
	_boss_lag_fill.anchor_bottom = 1.0
	_boss_lag_fill.anchor_left = 0.0
	_boss_lag_fill.anchor_right = 1.0
	_boss_lag_fill.color = Color("#FFC93C")
	bar_bg.add_child(_boss_lag_fill)

	_boss_hp_fill = ColorRect.new()
	_boss_hp_fill.anchor_top = 0.0
	_boss_hp_fill.anchor_bottom = 1.0
	_boss_hp_fill.anchor_left = 0.0
	_boss_hp_fill.anchor_right = 1.0
	_boss_hp_fill.color = Color("#FF3D6E")
	bar_bg.add_child(_boss_hp_fill)

	_boss_hp_text = Label.new()
	_boss_hp_text.set_anchors_preset(Control.PRESET_FULL_RECT)
	_boss_hp_text.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_boss_hp_text.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_boss_hp_text.add_theme_font_size_override("font_size", 12)
	_boss_hp_text.modulate = Color.WHITE
	bar_bg.add_child(_boss_hp_text)


func show_boss_bar(boss_name_text: String, current_hp: int, max_hp: int) -> void:
	_boss_max_hp = max(max_hp, 1)
	_boss_name_label.text = boss_name_text
	_boss_phase_label.text = "[PHASE I]"
	_boss_phase_label.modulate = Color("#7CF5FF")
	_boss_panel_style.border_color = Color("#FF3D6E")
	_boss_hp_fill.color = Color("#FF3D6E")

	var ratio: float = clamp(float(current_hp) / float(_boss_max_hp), 0.0, 1.0)
	_boss_hp_fill.anchor_right = ratio
	_boss_lag_fill.anchor_right = ratio
	_boss_hp_text.text = "%d / %d" % [current_hp, _boss_max_hp]

	_boss_container.visible = true
	_boss_container.modulate.a = 0.0
	var tw := create_tween()
	tw.tween_property(_boss_container, "modulate:a", 1.0, 0.35).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)


func update_boss_hp(current_hp: int, max_hp: int, phase: int = 1) -> void:
	_boss_max_hp = max(max_hp, 1)
	var clamped_hp: int = clamp(current_hp, 0, _boss_max_hp)
	var ratio: float = float(clamped_hp) / float(_boss_max_hp)

	_boss_hp_fill.anchor_right = ratio
	_boss_hp_text.text = "%d / %d" % [clamped_hp, _boss_max_hp]

	if phase >= 2:
		_boss_phase_label.text = "[PHASE II // OVERCLOCK]"
		_boss_phase_label.modulate = Color("#FFC93C")
		_boss_panel_style.border_color = Color("#FFC93C")
		_boss_hp_fill.color = Color("#E11D48")

	_boss_hp_fill.modulate = Color(1.8, 1.8, 1.8, 1.0)
	var flash_tw := create_tween()
	flash_tw.tween_property(_boss_hp_fill, "modulate", Color.WHITE, 0.14)

	if _boss_lag_tween != null and _boss_lag_tween.is_valid():
		_boss_lag_tween.kill()
	_boss_lag_tween = create_tween()
	_boss_lag_tween.tween_property(_boss_lag_fill, "anchor_right", ratio, 0.42)\
		.set_delay(0.12).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)


func hide_boss_bar() -> void:
	if not _boss_container.visible:
		return
	var tw := create_tween()
	tw.tween_property(_boss_container, "modulate:a", 0.0, 0.45)
	tw.tween_callback(func() -> void:
		_boss_container.visible = false
	)


# ==============================================================================
# 3. VICTORY SCREEN
# ==============================================================================
func _build_victory_screen() -> void:
	_victory_box = Control.new()
	_victory_box.visible = false
	_victory_box.set_anchors_preset(Control.PRESET_FULL_RECT)
	_victory_box.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_victory_box)

	# Full-rect dark backdrop (sibling of CenterContainer so anchors resolve)
	_victory_backdrop = ColorRect.new()
	_victory_backdrop.set_anchors_preset(Control.PRESET_FULL_RECT)
	_victory_backdrop.color = Color("#060912", 0.82)
	_victory_backdrop.mouse_filter = Control.MOUSE_FILTER_STOP
	_victory_box.add_child(_victory_backdrop)

	# Subtle CRT scanlines
	var scanlines := VBoxContainer.new()
	scanlines.set_anchors_preset(Control.PRESET_FULL_RECT)
	scanlines.mouse_filter = Control.MOUSE_FILTER_IGNORE
	scanlines.add_theme_constant_override("separation", 0)
	_victory_box.add_child(scanlines)
	for i in 48:
		var stripe := ColorRect.new()
		stripe.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		stripe.size_flags_vertical = Control.SIZE_EXPAND_FILL
		stripe.mouse_filter = Control.MOUSE_FILTER_IGNORE
		stripe.color = Color("#7CF5FF", 0.025 if i % 2 == 0 else 0.0)
		scanlines.add_child(stripe)

	# Rising celebratory Bit particles behind the card
	_victory_fx_layer = Control.new()
	_victory_fx_layer.set_anchors_preset(Control.PRESET_FULL_RECT)
	_victory_fx_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_victory_box.add_child(_victory_fx_layer)

	# Reveal light-sweep bar (echoes GameState scene transition flash)
	_victory_flash_bar = ColorRect.new()
	_victory_flash_bar.set_anchors_preset(Control.PRESET_HCENTER_WIDE)
	_victory_flash_bar.anchor_top = 0.5
	_victory_flash_bar.anchor_bottom = 0.5
	_victory_flash_bar.offset_top = -22.0
	_victory_flash_bar.offset_bottom = 22.0
	_victory_flash_bar.color = Color("#7CF5FF", 0.0)
	_victory_flash_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_victory_box.add_child(_victory_flash_bar)

	# Centered main card
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_victory_box.add_child(center)

	_victory_panel = PanelContainer.new()
	_victory_panel.custom_minimum_size = Vector2(660, 0)
	var style := StyleBoxFlat.new()
	style.bg_color = Color("#111624", 0.97)
	style.border_color = Color("#FFC93C")
	style.set_border_width_all(3)
	style.set_corner_radius_all(12)
	style.content_margin_left = 30
	style.content_margin_right = 30
	style.content_margin_top = 24
	style.content_margin_bottom = 26
	style.shadow_color = Color("#FFC93C", 0.24)
	style.shadow_size = 24
	style.shadow_offset = Vector2.ZERO
	_victory_panel.add_theme_stylebox_override("panel", style)
	center.add_child(_victory_panel)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 13)
	_victory_panel.add_child(vbox)

	# Top circuit rule + pulsing core emblem
	vbox.add_child(_build_victory_emblem())

	# Status pill badge
	var badge_center := CenterContainer.new()
	vbox.add_child(badge_center)

	var badge_pill := PanelContainer.new()
	var badge_style := StyleBoxFlat.new()
	badge_style.bg_color = Color("#0B1220", 0.95)
	badge_style.border_color = Color("#2EC4B6")
	badge_style.set_border_width_all(1)
	badge_style.set_corner_radius_all(6)
	badge_style.content_margin_left = 14
	badge_style.content_margin_right = 14
	badge_style.content_margin_top = 4
	badge_style.content_margin_bottom = 4
	badge_pill.add_theme_stylebox_override("panel", badge_style)
	badge_center.add_child(badge_pill)

	var badge := Label.new()
	badge.text = "// SYSTEM_RESTORE_COMPLETE  •  SECTOR 04 CLEARED //"
	badge.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	badge.modulate = Color("#7CF5FF")
	badge.add_theme_font_size_override("font_size", 12)
	badge_pill.add_child(badge)

	# Title uses font_color (not modulate) so child cyan/pink ghosts keep true hue
	var title := Label.new()
	title.text = VICTORY_TITLE_TEXT
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_color_override("font_color", Color("#FFC93C"))
	title.add_theme_font_size_override("font_size", 34)
	vbox.add_child(title)

	_victory_ghost_cyan = _create_victory_ghost(Color("#7CF5FF", 0.55))
	_victory_ghost_pink = _create_victory_ghost(Color("#FF3D6E", 0.55))
	title.add_child(_victory_ghost_cyan)
	title.add_child(_victory_ghost_pink)

	var subtitle := Label.new()
	subtitle.text = "Lord Glitch has been purged from the Kernel.\nAll system sectors are back online."
	subtitle.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	subtitle.modulate = Color("#CBD5E1")
	subtitle.add_theme_font_size_override("font_size", 14)
	vbox.add_child(subtitle)

	vbox.add_child(_build_victory_circuit_rule())

	# Rank row
	var rank_row := HBoxContainer.new()
	rank_row.alignment = BoxContainer.ALIGNMENT_CENTER
	rank_row.add_theme_constant_override("separation", 10)
	vbox.add_child(rank_row)

	var rank_caption := Label.new()
	rank_caption.text = "CLEAR PERFORMANCE RANK"
	rank_caption.modulate = Color("#94A3B8")
	rank_caption.add_theme_font_size_override("font_size", 12)
	rank_row.add_child(rank_caption)

	_victory_rank_pill = PanelContainer.new()
	var rank_style := StyleBoxFlat.new()
	rank_style.bg_color = Color("#1B2236")
	rank_style.border_color = Color("#FFC93C")
	rank_style.set_border_width_all(2)
	rank_style.set_corner_radius_all(6)
	rank_style.content_margin_left = 12
	rank_style.content_margin_right = 12
	rank_style.content_margin_top = 2
	rank_style.content_margin_bottom = 2
	_victory_rank_pill.add_theme_stylebox_override("panel", rank_style)
	rank_row.add_child(_victory_rank_pill)

	_victory_rank_label = Label.new()
	_victory_rank_label.text = "S"
	_victory_rank_label.modulate = Color("#FFC93C")
	_victory_rank_label.add_theme_font_size_override("font_size", 16)
	_victory_rank_pill.add_child(_victory_rank_label)

	# 2x2 Recessed Stat Card Grid
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 12)
	grid.add_theme_constant_override("v_separation", 12)
	vbox.add_child(grid)

	_victory_stat_tiles.clear()
	_victory_sector_pips.clear()

	# Tile 1: Boss Clear Time
	var time_tile := _make_stat_tile("BOSS CLEAR TIME", Color("#7CF5FF"))
	_victory_time_val = time_tile["value_label"] as Label
	grid.add_child(time_tile["node"] as PanelContainer)
	_victory_stat_tiles.append(time_tile["node"] as Control)

	# Tile 2: Sectors Restored + 4 LED pips
	var sec_tile := _make_stat_tile("SECTORS RESTORED", Color("#2EC4B6"))
	_victory_sectors_val = sec_tile["value_label"] as Label
	var pip_row := HBoxContainer.new()
	pip_row.alignment = BoxContainer.ALIGNMENT_CENTER
	pip_row.add_theme_constant_override("separation", 6)
	for i in 4:
		var pip := ColorRect.new()
		pip.custom_minimum_size = Vector2(22, 6)
		pip.color = Color("#1F2937")
		pip_row.add_child(pip)
		_victory_sector_pips.append(pip)
	(sec_tile["vbox"] as VBoxContainer).add_child(pip_row)
	grid.add_child(sec_tile["node"] as PanelContainer)
	_victory_stat_tiles.append(sec_tile["node"] as Control)

	# Tile 3: Total Bits Banked
	var bits_tile := _make_stat_tile("BITS BANKED", Color("#FFC93C"))
	_victory_bits_val = bits_tile["value_label"] as Label
	grid.add_child(bits_tile["node"] as PanelContainer)
	_victory_stat_tiles.append(bits_tile["node"] as Control)

	# Tile 4: Upgrade Build
	var upg_tile := _make_stat_tile("UPGRADE BUILD", Color("#3A86FF"))
	_victory_upgrades_val = upg_tile["value_label"] as Label
	_victory_upgrades_val.add_theme_font_size_override("font_size", 13)
	_victory_upgrades_val.modulate = Color("#E2E8F0")
	grid.add_child(upg_tile["node"] as PanelContainer)
	_victory_stat_tiles.append(upg_tile["node"] as Control)

	var footer_spacer := Control.new()
	footer_spacer.custom_minimum_size = Vector2(0, 4)
	vbox.add_child(footer_spacer)

	# Action buttons row
	_victory_btn_row = HBoxContainer.new()
	_victory_btn_row.add_theme_constant_override("separation", 16)
	_victory_btn_row.alignment = BoxContainer.ALIGNMENT_CENTER
	vbox.add_child(_victory_btn_row)

	_victory_rematch_btn = _make_victory_button("↻  REMATCH CITADEL", Color("#3A86FF"))
	_victory_rematch_btn.pressed.connect(_on_victory_rematch_pressed)
	_victory_btn_row.add_child(_victory_rematch_btn)

	_victory_menu_btn = _make_victory_button("▶  MAIN MENU", Color("#FFC93C"))
	_victory_menu_btn.pressed.connect(_return_to_main_menu)
	_victory_btn_row.add_child(_victory_menu_btn)

	_victory_rematch_btn.focus_neighbor_right = _victory_rematch_btn.get_path_to(_victory_menu_btn)
	_victory_menu_btn.focus_neighbor_left = _victory_menu_btn.get_path_to(_victory_rematch_btn)


func _build_victory_emblem() -> Control:
	var holder := Control.new()
	holder.custom_minimum_size = Vector2(0, 52)
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE

	var center_anchor := Control.new()
	center_anchor.anchor_left = 0.5
	center_anchor.anchor_right = 0.5
	center_anchor.anchor_top = 0.5
	center_anchor.anchor_bottom = 0.5
	holder.add_child(center_anchor)

	for side in [-1.0, 1.0]:
		var line := ColorRect.new()
		line.size = Vector2(120.0, 2.0)
		line.position = Vector2(36.0 if side > 0.0 else -156.0, -1.0)
		line.color = Color("#FFC93C", 0.45)
		center_anchor.add_child(line)

		var dot := ColorRect.new()
		dot.size = Vector2(6.0, 6.0)
		dot.position = Vector2(156.0 if side > 0.0 else -162.0, -3.0)
		dot.color = Color("#7CF5FF", 0.85)
		center_anchor.add_child(dot)

	_victory_emblem_outer = ColorRect.new()
	_victory_emblem_outer.size = Vector2(32.0, 32.0)
	_victory_emblem_outer.position = Vector2(-16.0, -16.0)
	_victory_emblem_outer.pivot_offset = Vector2(16.0, 16.0)
	_victory_emblem_outer.rotation = PI * 0.25
	_victory_emblem_outer.color = Color("#FFC93C")
	center_anchor.add_child(_victory_emblem_outer)

	var mid := ColorRect.new()
	mid.size = Vector2(22.0, 22.0)
	mid.position = Vector2(-11.0, -11.0)
	mid.pivot_offset = Vector2(11.0, 11.0)
	mid.rotation = PI * 0.25
	mid.color = Color("#111624")
	center_anchor.add_child(mid)

	_victory_emblem_inner = ColorRect.new()
	_victory_emblem_inner.size = Vector2(14.0, 14.0)
	_victory_emblem_inner.position = Vector2(-7.0, -7.0)
	_victory_emblem_inner.pivot_offset = Vector2(7.0, 7.0)
	_victory_emblem_inner.rotation = PI * 0.25
	_victory_emblem_inner.color = Color("#7CF5FF")
	center_anchor.add_child(_victory_emblem_inner)

	return holder


func _build_victory_circuit_rule() -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	row.alignment = BoxContainer.ALIGNMENT_CENTER

	var left_bar := ColorRect.new()
	left_bar.custom_minimum_size = Vector2(0, 2)
	left_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left_bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	left_bar.color = Color("#3A86FF", 0.45)
	row.add_child(left_bar)

	var node_dot := ColorRect.new()
	node_dot.custom_minimum_size = Vector2(8, 8)
	node_dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	node_dot.pivot_offset = Vector2(4, 4)
	node_dot.rotation = PI * 0.25
	node_dot.color = Color("#7CF5FF", 0.85)
	row.add_child(node_dot)

	var right_bar := ColorRect.new()
	right_bar.custom_minimum_size = Vector2(0, 2)
	right_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right_bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	right_bar.color = Color("#3A86FF", 0.45)
	row.add_child(right_bar)

	return row


func _create_victory_ghost(tint: Color) -> Label:
	var ghost := Label.new()
	ghost.text = VICTORY_TITLE_TEXT
	ghost.set_anchors_preset(Control.PRESET_FULL_RECT)
	ghost.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	ghost.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	ghost.show_behind_parent = true
	ghost.modulate = tint
	ghost.add_theme_font_size_override("font_size", 34)
	ghost.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return ghost


func _make_stat_tile(header_text: String, accent: Color) -> Dictionary:
	var card := PanelContainer.new()
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.custom_minimum_size = Vector2(0, 82)
	var card_style := StyleBoxFlat.new()
	card_style.bg_color = Color("#0C101B", 0.96)
	card_style.border_color = Color(accent, 0.55)
	card_style.set_border_width_all(2)
	card_style.set_corner_radius_all(8)
	card_style.content_margin_left = 14
	card_style.content_margin_right = 14
	card_style.content_margin_top = 10
	card_style.content_margin_bottom = 10
	card.add_theme_stylebox_override("panel", card_style)

	var box := VBoxContainer.new()
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_theme_constant_override("separation", 5)
	card.add_child(box)

	var hdr := Label.new()
	hdr.text = header_text
	hdr.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hdr.modulate = Color("#94A3B8")
	hdr.add_theme_font_size_override("font_size", 11)
	box.add_child(hdr)

	var val := Label.new()
	val.text = "--"
	val.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	val.modulate = accent
	val.add_theme_font_size_override("font_size", 21)
	box.add_child(val)

	return {"node": card, "vbox": box, "value_label": val}


func _make_victory_button(label_text: String, border_col: Color) -> Button:
	var btn := Button.new()
	btn.text = label_text
	btn.custom_minimum_size = Vector2(236, 48)
	btn.add_theme_font_size_override("font_size", 15)
	btn.add_theme_color_override("font_color", Color("#F8FAFC"))
	btn.add_theme_color_override("font_hover_color", Color("#FFFFFF"))
	btn.add_theme_color_override("font_pressed_color", Color("#0B0E17"))

	var normal := StyleBoxFlat.new()
	normal.bg_color = Color("#1E2333", 0.96)
	normal.border_color = border_col
	normal.set_border_width_all(3)
	normal.set_corner_radius_all(8)
	btn.add_theme_stylebox_override("normal", normal)

	var hover := normal.duplicate() as StyleBoxFlat
	hover.bg_color = Color("#2A3248")
	hover.border_color = Color("#FFC93C")
	btn.add_theme_stylebox_override("hover", hover)

	var focus_style := normal.duplicate() as StyleBoxFlat
	focus_style.bg_color = Color("#2A3248", 0.75)
	focus_style.border_color = Color("#7CF5FF")
	btn.add_theme_stylebox_override("focus", focus_style)

	var pressed := normal.duplicate() as StyleBoxFlat
	pressed.bg_color = border_col
	btn.add_theme_stylebox_override("pressed", pressed)

	btn.mouse_entered.connect(func() -> void:
		AudioManager.play_sfx("ui_hover", -5.0, 1.0, 0.03)
		btn.grab_focus()
	)
	btn.pressed.connect(func() -> void:
		AudioManager.play_sfx("ui_click", -3.0, 1.0, 0.03)
	)
	return btn


func _on_victory_rematch_pressed() -> void:
	get_tree().paused = false
	var gs := get_node_or_null("/root/GameState")
	if gs != null and gs.has_method("rollback_uncommitted"):
		gs.rollback_uncommitted()
	var current_path: String = ""
	if get_tree().current_scene != null:
		current_path = get_tree().current_scene.scene_file_path
	if not current_path.is_empty() and gs != null and gs.has_method("transition_to_scene"):
		gs.transition_to_scene(current_path, 0, true)
	else:
		get_tree().reload_current_scene()


func _format_battle_time(total_secs: float) -> String:
	var mins: int = int(total_secs) / 60
	var secs: float = fmod(total_secs, 60.0)
	return "%02d:%04.1f" % [mins, secs]


func _set_victory_time_display(val: float) -> void:
	if is_instance_valid(_victory_time_val):
		_victory_time_val.text = _format_battle_time(val)


func _set_victory_bits_display(val: float) -> void:
	if is_instance_valid(_victory_bits_val):
		_victory_bits_val.text = str(int(round(val)))


func _compute_victory_rank(battle_secs: float) -> Dictionary:
	if battle_secs <= 45.0:
		return {"grade": "S+", "color": Color("#FFC93C")}
	elif battle_secs <= 75.0:
		return {"grade": "S", "color": Color("#7CF5FF")}
	elif battle_secs <= 120.0:
		return {"grade": "A", "color": Color("#2EC4B6")}
	return {"grade": "B", "color": Color("#3A86FF")}


func _spawn_victory_particles() -> void:
	for child in _victory_fx_layer.get_children():
		child.queue_free()

	var palette: Array[Color] = [
		Color("#FFC93C"),
		Color("#7CF5FF"),
		Color("#2EC4B6"),
		Color("#3A86FF"),
		Color("#FF3D6E"),
	]
	var view_size: Vector2 = get_viewport().get_visible_rect().size
	for i in 26:
		var p := ColorRect.new()
		var sz: float = randf_range(5.0, 11.0)
		p.size = Vector2(sz, sz)
		p.pivot_offset = p.size * 0.5
		p.rotation = PI * 0.25 if i % 2 == 0 else 0.0
		p.color = Color(palette[i % palette.size()], randf_range(0.35, 0.78))
		p.mouse_filter = Control.MOUSE_FILTER_IGNORE
		p.position = Vector2(randf_range(20.0, maxf(view_size.x - 20.0, 60.0)), randf_range(0.0, view_size.y))
		_victory_fx_layer.add_child(p)
		_animate_victory_particle(p, randf_range(0.0, 1.2))


func _animate_victory_particle(p: ColorRect, start_delay: float = 0.0) -> void:
	if not is_instance_valid(p) or not p.is_inside_tree() or not _victory_shown:
		return
	var duration: float = randf_range(4.2, 7.2)
	var drift_x: float = p.position.x + randf_range(-42.0, 42.0)

	var tw := p.create_tween().set_pause_mode(Tween.TWEEN_PAUSE_PROCESS).set_parallel(true)
	tw.tween_property(p, "position:y", -28.0, duration).set_delay(start_delay).set_trans(Tween.TRANS_SINE)
	tw.tween_property(p, "position:x", drift_x, duration).set_delay(start_delay).set_trans(Tween.TRANS_SINE)
	tw.tween_property(p, "rotation", p.rotation + randf_range(-2.2, 2.2), duration).set_delay(start_delay)
	tw.chain().tween_callback(func() -> void:
		if not is_instance_valid(p) or not p.is_inside_tree() or not _victory_shown:
			return
		var vs: Vector2 = get_viewport().get_visible_rect().size
		p.position = Vector2(randf_range(20.0, maxf(vs.x - 20.0, 60.0)), vs.y + 18.0)
		_animate_victory_particle(p, 0.0)
	)


func _start_victory_ambient_anims() -> void:
	var pulse := _victory_emblem_inner.create_tween().set_loops().set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	pulse.tween_property(_victory_emblem_inner, "scale", Vector2(1.22, 1.22), 0.72).set_trans(Tween.TRANS_SINE)
	pulse.parallel().tween_property(_victory_emblem_outer, "rotation", PI * 0.25 + 0.18, 0.72).set_trans(Tween.TRANS_SINE)
	pulse.tween_property(_victory_emblem_inner, "scale", Vector2(0.88, 0.88), 0.72).set_trans(Tween.TRANS_SINE)
	pulse.parallel().tween_property(_victory_emblem_outer, "rotation", PI * 0.25 - 0.18, 0.72).set_trans(Tween.TRANS_SINE)

	var gtw := create_tween().set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	for step in 5:
		var ox: float = randf_range(2.0, 6.0) * (1.0 if step % 2 == 0 else -1.0)
		var oy: float = randf_range(-2.0, 2.0)
		gtw.tween_property(_victory_ghost_cyan, "position", Vector2(-ox, oy), 0.055)
		gtw.parallel().tween_property(_victory_ghost_pink, "position", Vector2(ox, -oy), 0.055)
	gtw.tween_property(_victory_ghost_cyan, "position", Vector2(-1.5, 0.0), 0.18)
	gtw.parallel().tween_property(_victory_ghost_pink, "position", Vector2(1.5, 0.0), 0.18)
	gtw.parallel().tween_property(_victory_ghost_cyan, "modulate:a", 0.22, 0.25)
	gtw.parallel().tween_property(_victory_ghost_pink, "modulate:a", 0.22, 0.25)


func show_victory_screen(stats: Dictionary = {}) -> void:
	if _victory_shown:
		return
	_victory_shown = true
	_overlay_box.visible = false
	_pause_btn.visible = false
	hide_boss_bar()

	var battle_secs: float = maxf(float(stats.get("battle_time", 0.0)), 0.0)
	var sectors_cleared: int = clampi(int(stats.get("sectors_cleared", 4)), 0, 4)
	var total_bits: int = maxi(int(stats.get("coins", 0)), 0)
	var hp_lv: int = int(stats.get("hp_level", 0))
	var slash_lv: int = int(stats.get("slash_level", 0))
	var cd_lv: int = int(stats.get("cooldown_level", 0))

	var rank_info: Dictionary = _compute_victory_rank(battle_secs)
	var rank_col: Color = rank_info["color"] as Color
	_victory_rank_label.text = str(rank_info["grade"])
	_victory_rank_label.modulate = rank_col
	var r_style := _victory_rank_pill.get_theme_stylebox("panel") as StyleBoxFlat
	if r_style != null:
		r_style.border_color = rank_col

	_victory_time_val.text = _format_battle_time(0.0)
	_victory_sectors_val.text = "%d / 4" % sectors_cleared
	for i in _victory_sector_pips.size():
		_victory_sector_pips[i].color = Color("#2EC4B6") if i < sectors_cleared else Color("#1F2937")
	_victory_bits_val.text = "0"
	_victory_upgrades_val.text = "HP Lv.%d  •  BLADE Lv.%d  •  CLK Lv.%d" % [hp_lv, slash_lv, cd_lv]

	get_tree().paused = true
	_victory_box.visible = true
	_victory_backdrop.modulate.a = 0.0
	_victory_panel.modulate.a = 0.0
	_victory_btn_row.modulate.a = 0.0
	for tile in _victory_stat_tiles:
		tile.modulate.a = 0.0

	_spawn_victory_particles()

	# Wait one frame so CenterContainer resolves panel.size for a centered pivot
	await get_tree().process_frame
	if not is_instance_valid(_victory_panel) or not is_inside_tree():
		return
	_victory_panel.pivot_offset = _victory_panel.size * 0.5
	_victory_panel.scale = Vector2(0.88, 0.88)

	# Dedicated flash-sweep tween so alpha never conflicts in parallel
	var flash_tw := create_tween().set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	flash_tw.tween_property(_victory_flash_bar, "color:a", 0.85, 0.12)
	flash_tw.tween_property(_victory_flash_bar, "offset_top", -2.0, 0.28)
	flash_tw.parallel().tween_property(_victory_flash_bar, "offset_bottom", 2.0, 0.28)
	flash_tw.parallel().tween_property(_victory_flash_bar, "color:a", 0.0, 0.28)

	# Backdrop, card pop-in, and staggered stat tiles
	var intro := create_tween().set_pause_mode(Tween.TWEEN_PAUSE_PROCESS).set_parallel(true)
	intro.tween_property(_victory_backdrop, "modulate:a", 1.0, 0.35).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	intro.tween_property(_victory_panel, "modulate:a", 1.0, 0.34).set_delay(0.08).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	intro.tween_property(_victory_panel, "scale", Vector2.ONE, 0.42).set_delay(0.08).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	for i in _victory_stat_tiles.size():
		intro.tween_property(_victory_stat_tiles[i], "modulate:a", 1.0, 0.24).set_delay(0.24 + float(i) * 0.08)

	# Animated count-ups for Clear Time and Bits Banked
	var count_tw := create_tween().set_pause_mode(Tween.TWEEN_PAUSE_PROCESS).set_parallel(true)
	count_tw.tween_method(_set_victory_time_display, 0.0, battle_secs, 0.70)\
		.set_delay(0.26).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	count_tw.tween_method(_set_victory_bits_display, 0.0, float(total_bits), 0.70)\
		.set_delay(0.38).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)

	# Buttons fade-in + default keyboard focus
	var btn_tw := create_tween().set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	btn_tw.tween_interval(0.45)
	btn_tw.tween_property(_victory_btn_row, "modulate:a", 1.0, 0.25)
	btn_tw.tween_callback(func() -> void:
		if is_instance_valid(_victory_menu_btn):
			_victory_menu_btn.grab_focus()
	)

	_start_victory_ambient_anims()


# ==============================================================================
# 4. SIGNAL HANDLERS & NAVIGATION
# ==============================================================================
func _return_to_main_menu() -> void:
	get_tree().paused = false
	var gs := get_node_or_null("/root/GameState")
	if gs != null and gs.has_method("rollback_uncommitted"):
		gs.rollback_uncommitted()
	if gs != null and gs.has_method("transition_to_scene"):
		gs.transition_to_scene(main_menu_path, 0, false)
	else:
		get_tree().change_scene_to_file(main_menu_path)


func _on_health_changed(current_hp: int, max_hp: int) -> void:
	for child in _hp_row.get_children():
		child.queue_free()
	for i in max_hp:
		var pip := ColorRect.new()
		pip.custom_minimum_size = Vector2(24, 14)
		pip.color = Color("#FF5D5D") if i < current_hp else Color("#1F2937")
		_hp_row.add_child(pip)


func _on_coins_changed(amount: int) -> void:
	_coins_label.text = "Bits: %d" % amount


func _on_skill_used(skill_name: String, cooldown_seconds: float) -> void:
	match skill_name:
		"Cursor Slash":
			_slash_left = cooldown_seconds
		"Data Bolt":
			_bolt_left = cooldown_seconds
		"Debug Nova":
			_nova_left = cooldown_seconds


func _on_skills_unlocked_changed(has_bolt: bool, has_nova: bool) -> void:
	_has_bolt = has_bolt
	_has_nova = has_nova
