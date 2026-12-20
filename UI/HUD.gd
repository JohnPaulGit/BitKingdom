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
var _victory_box: CenterContainer
var _victory_stats_label: Label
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
	_overlay_box.visible = paused
	# Inside _toggle_pause():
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
	if _victory_shown:
		return
	get_tree().paused = true
	AudioManager.stop_bgm(0.45)
	_overlay_title.text = "CRITICAL ERROR: PATCH OFFLINE"
	_overlay_title.modulate = Color("#FF5D5D")
	_resume_btn.visible = false
	_overlay_box.visible = true
	# Inside _on_patch_died():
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
	_victory_box = CenterContainer.new()
	_victory_box.visible = false
	_victory_box.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_victory_box)

	var backdrop := ColorRect.new()
	backdrop.set_anchors_preset(Control.PRESET_FULL_RECT)
	backdrop.color = Color("#090C16", 0.72)
	backdrop.mouse_filter = Control.MOUSE_FILTER_STOP
	_victory_box.add_child(backdrop)

	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(520, 0)
	var style := StyleBoxFlat.new()
	style.bg_color = Color("#141928", 0.97)
	style.border_color = Color("#FFC93C")
	style.set_border_width_all(3)
	style.set_corner_radius_all(12)
	style.set_content_margin_all(28)
	panel.add_theme_stylebox_override("panel", style)
	_victory_box.add_child(panel)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 14)
	panel.add_child(vbox)

	var badge := Label.new()
	badge.text = "SECTOR 04 // KERNEL CITADEL CLEARED"
	badge.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	badge.modulate = Color("#7CF5FF")
	badge.add_theme_font_size_override("font_size", 14)
	vbox.add_child(badge)

	var title := Label.new()
	title.text = "BIT KINGDOM RESTORED!"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.modulate = Color("#FFC93C")
	title.add_theme_font_size_override("font_size", 28)
	vbox.add_child(title)

	var subtitle := Label.new()
	subtitle.text = "Lord Glitch has been purged from the Kernel.\nAll system sectors are back online."
	subtitle.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	subtitle.modulate = Color("#CBD5E1")
	subtitle.add_theme_font_size_override("font_size", 15)
	vbox.add_child(subtitle)

	var stats_panel := PanelContainer.new()
	var stats_style := StyleBoxFlat.new()
	stats_style.bg_color = Color("#0D111C", 0.9)
	stats_style.border_color = Color("#3A86FF")
	stats_style.set_border_width_all(2)
	stats_style.set_corner_radius_all(8)
	stats_style.set_content_margin_all(14)
	stats_panel.add_theme_stylebox_override("panel", stats_style)
	vbox.add_child(stats_panel)

	_victory_stats_label = Label.new()
	_victory_stats_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_victory_stats_label.modulate = Color("#E2E8F0")
	_victory_stats_label.add_theme_font_size_override("font_size", 15)
	stats_panel.add_child(_victory_stats_label)

	var btn_row := HBoxContainer.new()
	btn_row.add_theme_constant_override("separation", 14)
	btn_row.alignment = BoxContainer.ALIGNMENT_CENTER
	vbox.add_child(btn_row)

	var rematch_btn := _make_victory_button("REMATCH CITADEL", Color("#3A86FF"))
	rematch_btn.pressed.connect(func() -> void:
		get_tree().paused = false
		var gs := get_node_or_null("/root/GameState")
		if gs != null and gs.has_method("rollback_uncommitted"):
			gs.rollback_uncommitted()
		get_tree().reload_current_scene()
	)
	btn_row.add_child(rematch_btn)

	var menu_btn := _make_victory_button("MAIN MENU", Color("#FFC93C"))
	menu_btn.pressed.connect(_return_to_main_menu)
	btn_row.add_child(menu_btn)


func _make_victory_button(label_text: String, border_col: Color) -> Button:
	var btn := Button.new()
	btn.text = label_text
	btn.custom_minimum_size = Vector2(200, 44)
	btn.add_theme_font_size_override("font_size", 15)

	var normal := StyleBoxFlat.new()
	normal.bg_color = Color("#1E2538")
	normal.border_color = border_col
	normal.set_border_width_all(2)
	normal.set_corner_radius_all(8)
	btn.add_theme_stylebox_override("normal", normal)

	var hover := normal.duplicate()
	hover.bg_color = Color("#2A344D")
	hover.border_color = Color("#7CF5FF")
	btn.add_theme_stylebox_override("hover", hover)
	return btn


func show_victory_screen(stats: Dictionary = {}) -> void:
	if _victory_shown:
		return
	_victory_shown = true
	_overlay_box.visible = false
	_pause_btn.visible = false
	hide_boss_bar()

	var battle_secs: float = float(stats.get("battle_time", 0.0))
	var mins: int = int(battle_secs) / 60
	var secs: float = fmod(battle_secs, 60.0)
	var time_str: String = "%02d:%04.1f" % [mins, secs]

	var sectors_cleared: int = int(stats.get("sectors_cleared", 4))
	var total_bits: int = int(stats.get("coins", 0))
	var hp_lv: int = int(stats.get("hp_level", 0))
	var slash_lv: int = int(stats.get("slash_level", 0))
	var cd_lv: int = int(stats.get("cooldown_level", 0))

	_victory_stats_label.text = (
		"BOSS CLEAR TIME:  %s\n" % time_str +
		"SECTORS RESTORED:  %d / 4\n" % sectors_cleared +
		"TOTAL BITS BANKED:  %d\n" % total_bits +
		"UPGRADES:  HP Lv.%d  |  Blade Lv.%d  |  Cooldown Lv.%d" % [hp_lv, slash_lv, cd_lv]
	)

	get_tree().paused = true
	_victory_box.visible = true
	_victory_box.modulate.a = 0.0
	var tw := create_tween()
	tw.tween_property(_victory_box, "modulate:a", 1.0, 0.45).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)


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
