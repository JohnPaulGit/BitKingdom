extends CanvasLayer

@export var patch_path: NodePath = ^"../Patch"
@export var main_menu_path: String = "res://UI/MainMenu.tscn"

const SHARDS_PER_HP: int = 4

var _patch: CharacterBody2D
var _hp_row: HBoxContainer
var _shard_label: Label
var _health_shards: int = 0
var _shards_per_hp: int = SHARDS_PER_HP
var _last_hp: int = 0
var _last_max_hp: int = 0
var _coins_label: Label
var _kills_label: Label
var _slash_label: Label
var _bolt_label: Label
var _nova_label: Label
var _pause_btn: Button
var _defeat_toast: Label
var _defeat_toast_tween: Tween
var _coins_flash_tween: Tween

var _slash_left: float = 0.0
var _bolt_left: float = 0.0
var _nova_left: float = 0.0
var _has_bolt: bool = false
var _has_nova: bool = false

var _enemies_defeated: int = 0
var _bits_dropped_total: int = 0
var _pending_drop_amount: int = 0
var _last_coins: int = -1
var _sector_elapsed: float = 0.0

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

# --- Elder Root Guard Alert & Objective Banner UI ---
const ELDER_ALERT_PORTRAIT_PATH: String = "res://Assets/ElderRoot_Frames.svg"
const ELDER_ALERT_KEYCAPS: Array[String] = ["[J]", "[K]", "[L]", "[E]", "[SPACE]", "[ESC]"]
var _guard_banner: PanelContainer
var _guard_banner_style: StyleBoxFlat
var _guard_banner_title: Label
var _guard_banner_sub: Label
var _guard_banner_pulse_tween: Tween
var _guard_banner_fade_tween: Tween
var _guard_banner_active: bool = false

var _elder_alert_overlay: Control
var _elder_alert_dim: ColorRect
var _elder_alert_card: PanelContainer
var _elder_alert_card_style: StyleBoxFlat
var _elder_alert_pulse_tween: Tween
var _elder_alert_counter: Label
var _elder_alert_text: RichTextLabel
var _elder_alert_dots: HBoxContainer
var _elder_alert_btn: Button
var _elder_alert_lines: Array[String] = []
var _elder_alert_idx: int = 0
var _elder_alert_active: bool = false
var _elder_alert_typing: bool = false
var _elder_alert_type_tween: Tween
var _elder_alert_input_lock: float = 0.0
var _elder_alert_blip_timer: float = 0.0
var _elder_alert_prev_paused: bool = false
var _elder_alert_keycap_regex: RegEx = RegEx.new()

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

# --- Death Screen UI ---
const DEATH_TITLE_TEXT: String = "PATCH OFFLINE"

var _death_box: Control
var _death_backdrop: ColorRect
var _death_flash_bar: ColorRect
var _death_fx_layer: Control
var _death_panel: PanelContainer
var _death_ghost_cyan: Label
var _death_ghost_pink: Label
var _death_emblem_outer: ColorRect
var _death_emblem_inner: ColorRect
var _death_emblem_shard: ColorRect
var _death_dump_label: Label
var _death_dump_fill: ColorRect
var _death_vignette_rects: Array[ColorRect] = []
var _death_stat_tiles: Array[Control] = []
var _death_time_val: Label
var _death_kills_val: Label
var _death_bits_val: Label
var _death_build_val: Label
var _death_btn_row: HBoxContainer
var _death_retry_btn: Button
var _death_menu_btn: Button
var _death_hint_label: Label
var _death_shown: bool = false
var _death_input_ready: bool = false
var _death_pending: bool = false
var _qrf_retrying: bool = false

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
	_build_guard_alert_banner()
	_build_boss_bar()
	_build_elder_alert_overlay()
	_build_death_screen()
	_build_victory_screen()

	_patch = get_node_or_null(patch_path)
	if _patch:
		_patch.health_changed.connect(_on_health_changed)
		_patch.coins_changed.connect(_on_coins_changed)
		_patch.skill_used.connect(_on_skill_used)
		_patch.died.connect(_on_patch_died)
		if _patch.has_signal("skills_unlocked_changed"):
			_patch.skills_unlocked_changed.connect(_on_skills_unlocked_changed)
		var gs := get_node_or_null("/root/GameState")
		_shards_per_hp = SHARDS_PER_HP
		if gs != null:
			if "health_shards" in gs:
				_health_shards = maxi(int(gs.health_shards), 0) % _shards_per_hp
			if gs.has_signal("health_shards_changed") and not gs.health_shards_changed.is_connected(_on_health_shards_changed):
				gs.health_shards_changed.connect(_on_health_shards_changed)
		else:
			_health_shards = maxi(int(_patch.get_meta("health_shards", 0)), 0) % _shards_per_hp
		_rebuild_hp_bar(_patch.hp, _patch.max_hp)
		_on_coins_changed(_patch.coins)
		_on_skills_unlocked_changed(bool(_patch.get("has_data_bolt")), bool(_patch.get("has_debug_nova")))

	var tree := get_tree()
	if tree != null and not tree.node_added.is_connected(_on_node_added):
		tree.node_added.connect(_on_node_added)
	call_deferred("_hook_existing_enemies")

	var am := get_node_or_null("/root/AudioManager")
	if am != null and am.has_signal("settings_changed"):
		am.settings_changed.connect(_sync_audio_ui)
	_sync_audio_ui()


func _exit_tree() -> void:
	if _elder_alert_active:
		_elder_alert_active = false
		var active_tree := get_tree()
		if active_tree != null:
			active_tree.paused = false
	var tree := get_tree()
	if tree != null and tree.node_added.is_connected(_on_node_added):
		tree.node_added.disconnect(_on_node_added)
	var gs := get_node_or_null("/root/GameState")
	if gs != null and gs.has_signal("health_shards_changed") and gs.health_shards_changed.is_connected(_on_health_shards_changed):
		gs.health_shards_changed.disconnect(_on_health_shards_changed)
	var am := get_node_or_null("/root/AudioManager")
	if am != null and am.has_signal("settings_changed") and am.settings_changed.is_connected(_sync_audio_ui):
		am.settings_changed.disconnect(_sync_audio_ui)


func _process(delta: float) -> void:
	if _elder_alert_active:
		_elder_alert_input_lock = maxf(_elder_alert_input_lock - delta, 0.0)
		if _elder_alert_typing:
			_elder_alert_blip_timer -= delta
			if _elder_alert_blip_timer <= 0.0:
				_elder_alert_blip_timer = 0.065
				AudioManager.play_sfx("dialogue_blip", -6.0, randf_range(0.95, 1.08), 0.03)
	if get_tree().paused or _victory_shown or _death_shown:
		return
	if not _death_pending:
		_sector_elapsed += delta
	_slash_left = max(_slash_left - delta, 0.0)
	_bolt_left = max(_bolt_left - delta, 0.0)
	_nova_left = max(_nova_left - delta, 0.0)

	_slash_label.text = "[J] Slash: READY" if _slash_left <= 0.0 else "[J] Slash: %.1fs" % _slash_left

	if _has_bolt:
		_bolt_label.text = "[K] Data Bolt: READY" if _bolt_left <= 0.0 else "[K] Data Bolt: %.1fs" % _bolt_left
		_bolt_label.modulate = Color("#2EC4B6") if _bolt_left <= 0.0 else Color("#64748B")
	else:
		_bolt_label.text = "[K] Data Bolt: LOCKED"
		_bolt_label.modulate = Color("#475569")

	if _has_nova:
		_nova_label.text = "[L] ULT Nova: READY" if _nova_left <= 0.0 else "[L] ULT Nova: %.1fs" % _nova_left
		_nova_label.modulate = Color("#FFC93C") if _nova_left <= 0.0 else Color("#926B24")
	else:
		_nova_label.text = "[L] ULT Nova: LOCKED"
		_nova_label.modulate = Color("#475569")


func _unhandled_input(event: InputEvent) -> void:
	if _elder_alert_active:
		if event is InputEventKey and event.pressed and not event.echo:
			var code: int = event.physical_keycode
			if _elder_alert_input_lock <= 0.0:
				if code == KEY_E or code == KEY_SPACE or code == KEY_ENTER or code == KEY_KP_ENTER:
					_qrf_mark_input_handled()
					_advance_elder_alert()
					return
				elif code == KEY_ESCAPE:
					_qrf_mark_input_handled()
					_close_elder_alert()
					return
			if code in [KEY_A, KEY_S, KEY_D, KEY_W, KEY_LEFT, KEY_RIGHT, KEY_UP, KEY_DOWN, KEY_J, KEY_K, KEY_L, KEY_SHIFT, KEY_E, KEY_SPACE, KEY_ENTER, KEY_KP_ENTER, KEY_ESCAPE]:
				_qrf_mark_input_handled()
		return
	if _victory_shown:
		return
	if _death_shown:
		if _death_input_ready and not _qrf_retrying and event is InputEventKey and event.pressed and not event.echo:
			if event.physical_keycode == KEY_R:
				_qrf_mark_input_handled()
				AudioManager.play_sfx("ui_click", -3.0, 1.0, 0.03)
				_on_retry_pressed()
		return
	if _death_pending:
		return
	if event is InputEventKey and event.pressed and not event.echo:
		if event.physical_keycode == KEY_ESCAPE and _patch and not _patch.is_dead:
			_qrf_mark_input_handled()
			_toggle_pause()


func _toggle_pause() -> void:
	if _victory_shown or _death_shown or _death_pending or _elder_alert_active:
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
	if _victory_shown or _death_shown or _death_pending:
		return
	_death_pending = true
	if _pause_btn != null:
		_pause_btn.visible = false
	_close_elder_alert(true)
	hide_guard_objective()
	_clear_defeat_toast()
	if _unlock_tween != null and _unlock_tween.is_valid():
		_unlock_tween.kill()
	if _unlock_banner != null:
		_unlock_banner.visible = false

	await get_tree().create_timer(1.1, false).timeout
	if _victory_shown or _death_shown or not is_instance_valid(self) or not is_inside_tree():
		return
	_show_death_screen()


# ==============================================================================
# 1. PLAYER HUD, SKILL UNLOCK BANNER & PAUSE OVERLAY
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

	var hp_wrap := HBoxContainer.new()
	hp_wrap.custom_minimum_size = Vector2(0, 18)
	hp_wrap.add_theme_constant_override("separation", 8)
	box.add_child(hp_wrap)

	_hp_row = HBoxContainer.new()
	_hp_row.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	hp_wrap.add_child(_hp_row)

	_shard_label = Label.new()
	_shard_label.visible = false
	_shard_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_shard_label.modulate = Color("#4ADE80")
	_shard_label.add_theme_font_size_override("font_size", 12)
	hp_wrap.add_child(_shard_label)

	var stats_row := HBoxContainer.new()
	stats_row.add_theme_constant_override("separation", 18)
	box.add_child(stats_row)

	_coins_label = Label.new()
	_coins_label.text = "Bits: 0"
	stats_row.add_child(_coins_label)

	_kills_label = Label.new()
	_kills_label.text = "Bugs Fixed: 0"
	_kills_label.modulate = Color("#94A3B8")
	stats_row.add_child(_kills_label)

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

	var hover_style := btn_style.duplicate() as StyleBoxFlat
	hover_style.border_color = Color("#FFC93C")
	_pause_btn.add_theme_stylebox_override("hover", hover_style)

	_pause_btn.pressed.connect(func() -> void:
		if _patch and not _patch.is_dead and not _victory_shown and not _death_shown:
			_toggle_pause()
	)
	add_child(_pause_btn)

	_defeat_toast = Label.new()
	_defeat_toast.visible = false
	_defeat_toast.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_defeat_toast.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_defeat_toast.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	_defeat_toast.offset_left = -320.0
	_defeat_toast.offset_right = -20.0
	_defeat_toast.offset_top = 60.0
	_defeat_toast.offset_bottom = 86.0
	_defeat_toast.add_theme_font_size_override("font_size", 13)
	add_child(_defeat_toast)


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
	if _death_shown or _death_pending or _victory_shown:
		return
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
	retry_btn.pressed.connect(_on_retry_pressed)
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
# 3. DEATH SCREEN ("PATCH OFFLINE")
# ==============================================================================
func _build_death_screen() -> void:
	_death_box = Control.new()
	_death_box.visible = false
	_death_box.set_anchors_preset(Control.PRESET_FULL_RECT)
	_death_box.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_death_box)

	# Full-rect dark crimson blackout backdrop
	_death_backdrop = ColorRect.new()
	_death_backdrop.set_anchors_preset(Control.PRESET_FULL_RECT)
	_death_backdrop.color = Color("#0A050B", 0.86)
	_death_backdrop.mouse_filter = Control.MOUSE_FILTER_STOP
	_death_box.add_child(_death_backdrop)

	# Red-tinted CRT scanlines
	var scanlines := VBoxContainer.new()
	scanlines.set_anchors_preset(Control.PRESET_FULL_RECT)
	scanlines.mouse_filter = Control.MOUSE_FILTER_IGNORE
	scanlines.add_theme_constant_override("separation", 0)
	_death_box.add_child(scanlines)
	for i in 48:
		var stripe := ColorRect.new()
		stripe.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		stripe.size_flags_vertical = Control.SIZE_EXPAND_FILL
		stripe.mouse_filter = Control.MOUSE_FILTER_IGNORE
		stripe.color = Color("#FF3D6E", 0.032 if i % 2 == 0 else 0.0)
		scanlines.add_child(stripe)

	# Screen-edge danger vignette frame
	_death_vignette_rects.clear()
	var edges: Array[Dictionary] = [
		{"al": 0.0, "ar": 1.0, "at": 0.0, "ab": 0.0, "ol": 0.0, "or": 0.0, "ot": 0.0, "ob": 14.0},
		{"al": 0.0, "ar": 1.0, "at": 1.0, "ab": 1.0, "ol": 0.0, "or": 0.0, "ot": -14.0, "ob": 0.0},
		{"al": 0.0, "ar": 0.0, "at": 0.0, "ab": 1.0, "ol": 0.0, "or": 14.0, "ot": 0.0, "ob": 0.0},
		{"al": 1.0, "ar": 1.0, "at": 0.0, "ab": 1.0, "ol": -14.0, "or": 0.0, "ot": 0.0, "ob": 0.0},
	]
	for e in edges:
		var strip := ColorRect.new()
		strip.anchor_left = float(e["al"])
		strip.anchor_right = float(e["ar"])
		strip.anchor_top = float(e["at"])
		strip.anchor_bottom = float(e["ab"])
		strip.offset_left = float(e["ol"])
		strip.offset_right = float(e["or"])
		strip.offset_top = float(e["ot"])
		strip.offset_bottom = float(e["ob"])
		strip.color = Color("#FF2A55", 0.34)
		strip.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_death_box.add_child(strip)
		_death_vignette_rects.append(strip)

	# Falling glitched pixel debris behind the terminal card
	_death_fx_layer = Control.new()
	_death_fx_layer.set_anchors_preset(Control.PRESET_FULL_RECT)
	_death_fx_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_death_box.add_child(_death_fx_layer)

	# Horizontal glitch tear-flash bar on reveal
	_death_flash_bar = ColorRect.new()
	_death_flash_bar.set_anchors_preset(Control.PRESET_HCENTER_WIDE)
	_death_flash_bar.anchor_top = 0.5
	_death_flash_bar.anchor_bottom = 0.5
	_death_flash_bar.offset_top = -24.0
	_death_flash_bar.offset_bottom = 24.0
	_death_flash_bar.color = Color("#FF3D6E", 0.0)
	_death_flash_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_death_box.add_child(_death_flash_bar)

	# Centered critical-error terminal card
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_death_box.add_child(center)

	_death_panel = PanelContainer.new()
	_death_panel.custom_minimum_size = Vector2(640, 0)
	var style := StyleBoxFlat.new()
	style.bg_color = Color("#140E18", 0.97)
	style.border_color = Color("#FF3D6E")
	style.set_border_width_all(3)
	style.set_corner_radius_all(12)
	style.content_margin_left = 30
	style.content_margin_right = 30
	style.content_margin_top = 24
	style.content_margin_bottom = 22
	style.shadow_color = Color("#FF3D6E", 0.28)
	style.shadow_size = 26
	style.shadow_offset = Vector2.ZERO
	_death_panel.add_theme_stylebox_override("panel", style)
	center.add_child(_death_panel)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 12)
	_death_panel.add_child(vbox)

	# Top fractured warning emblem
	vbox.add_child(_build_death_emblem())

	# Error pill badge
	var badge_center := CenterContainer.new()
	vbox.add_child(badge_center)

	var badge_pill := PanelContainer.new()
	var badge_style := StyleBoxFlat.new()
	badge_style.bg_color = Color("#1D0B14", 0.96)
	badge_style.border_color = Color("#FF5D5D")
	badge_style.set_border_width_all(1)
	badge_style.set_corner_radius_all(6)
	badge_style.content_margin_left = 14
	badge_style.content_margin_right = 14
	badge_style.content_margin_top = 4
	badge_style.content_margin_bottom = 4
	badge_pill.add_theme_stylebox_override("panel", badge_style)
	badge_center.add_child(badge_pill)

	var badge := Label.new()
	badge.text = "// ERR_0xDEAD_PATCH  •  KERNEL PANIC //"
	badge.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	badge.modulate = Color("#FFC93C")
	badge.add_theme_font_size_override("font_size", 12)
	badge_pill.add_child(badge)

	# Glitch title uses font_color (not modulate) so child ghosts keep true hue
	var title := Label.new()
	title.text = DEATH_TITLE_TEXT
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_color_override("font_color", Color("#FF5D5D"))
	title.add_theme_font_size_override("font_size", 36)
	vbox.add_child(title)

	_death_ghost_cyan = _create_glitch_ghost(DEATH_TITLE_TEXT, Color("#7CF5FF", 0.58), 36)
	_death_ghost_pink = _create_glitch_ghost(DEATH_TITLE_TEXT, Color("#FF3D6E", 0.58), 36)
	title.add_child(_death_ghost_cyan)
	title.add_child(_death_ghost_pink)

	var subtitle := Label.new()
	subtitle.text = "Critical integrity failure detected.\nCore thread terminated before sector sync."
	subtitle.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	subtitle.modulate = Color("#CBD5E1")
	subtitle.add_theme_font_size_override("font_size", 14)
	vbox.add_child(subtitle)

	# Stalled core-dump progress readout
	var dump_box := VBoxContainer.new()
	dump_box.add_theme_constant_override("separation", 4)
	vbox.add_child(dump_box)

	_death_dump_label = Label.new()
	_death_dump_label.text = "CORE DUMP: 0%  [WRITING...]"
	_death_dump_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_death_dump_label.modulate = Color("#FF5D5D")
	_death_dump_label.add_theme_font_size_override("font_size", 11)
	dump_box.add_child(_death_dump_label)

	var dump_track := Control.new()
	dump_track.custom_minimum_size = Vector2(0, 8)
	dump_box.add_child(dump_track)

	var dump_bg := ColorRect.new()
	dump_bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	dump_bg.color = Color("#261320")
	dump_track.add_child(dump_bg)

	_death_dump_fill = ColorRect.new()
	_death_dump_fill.anchor_left = 0.0
	_death_dump_fill.anchor_top = 0.0
	_death_dump_fill.anchor_right = 0.0
	_death_dump_fill.anchor_bottom = 1.0
	_death_dump_fill.color = Color("#FF3D6E")
	dump_track.add_child(_death_dump_fill)

	vbox.add_child(_build_death_circuit_rule())

	# 2x2 Recessed Diagnostic Stat Tiles
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 12)
	grid.add_theme_constant_override("v_separation", 12)
	vbox.add_child(grid)

	_death_stat_tiles.clear()

	var time_tile := _make_stat_tile("UPTIME", Color("#7CF5FF"))
	_death_time_val = time_tile["value_label"] as Label
	grid.add_child(time_tile["node"] as PanelContainer)
	_death_stat_tiles.append(time_tile["node"] as Control)

	var kills_tile := _make_stat_tile("BUGS FIXED", Color("#2EC4B6"))
	_death_kills_val = kills_tile["value_label"] as Label
	grid.add_child(kills_tile["node"] as PanelContainer)
	_death_stat_tiles.append(kills_tile["node"] as Control)

	var bits_tile := _make_stat_tile("BITS HELD", Color("#FFC93C"))
	_death_bits_val = bits_tile["value_label"] as Label
	grid.add_child(bits_tile["node"] as PanelContainer)
	_death_stat_tiles.append(bits_tile["node"] as Control)

	var build_tile := _make_stat_tile("BUILD SNAPSHOT", Color("#FF5D5D"))
	_death_build_val = build_tile["value_label"] as Label
	_death_build_val.add_theme_font_size_override("font_size", 13)
	_death_build_val.modulate = Color("#E2E8F0")
	grid.add_child(build_tile["node"] as PanelContainer)
	_death_stat_tiles.append(build_tile["node"] as Control)

	var spacer := Control.new()
	spacer.custom_minimum_size = Vector2(0, 4)
	vbox.add_child(spacer)

	# Action buttons
	_death_btn_row = HBoxContainer.new()
	_death_btn_row.add_theme_constant_override("separation", 16)
	_death_btn_row.alignment = BoxContainer.ALIGNMENT_CENTER
	vbox.add_child(_death_btn_row)

	_death_retry_btn = _make_victory_button("↻  RETRY SECTOR", Color("#FF5D5D"))
	_death_retry_btn.pressed.connect(_on_retry_pressed)
	_death_btn_row.add_child(_death_retry_btn)

	_death_menu_btn = _make_victory_button("◀  MAIN MENU", Color("#3A86FF"))
	_death_menu_btn.pressed.connect(_return_to_main_menu)
	_death_btn_row.add_child(_death_menu_btn)

	_death_retry_btn.focus_neighbor_right = _death_retry_btn.get_path_to(_death_menu_btn)
	_death_menu_btn.focus_neighbor_left = _death_menu_btn.get_path_to(_death_retry_btn)

	_death_hint_label = Label.new()
	_death_hint_label.text = "[R] Quick Retry  •  [Enter] Confirm  •  [←/→ or A/D] Navigate"
	_death_hint_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_death_hint_label.modulate = Color("#64748B")
	_death_hint_label.add_theme_font_size_override("font_size", 11)
	vbox.add_child(_death_hint_label)


func _build_death_emblem() -> Control:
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
		line.color = Color("#FF3D6E", 0.5)
		center_anchor.add_child(line)

		var dot := ColorRect.new()
		dot.size = Vector2(6.0, 6.0)
		dot.position = Vector2(156.0 if side > 0.0 else -162.0, -3.0)
		dot.color = Color("#FFC93C", 0.9)
		center_anchor.add_child(dot)

	# Fractured cyan shard drifting off the top-right corner
	_death_emblem_shard = ColorRect.new()
	_death_emblem_shard.size = Vector2(10.0, 10.0)
	_death_emblem_shard.position = Vector2(11.0, -17.0)
	_death_emblem_shard.pivot_offset = Vector2(5.0, 5.0)
	_death_emblem_shard.rotation = PI * 0.25
	_death_emblem_shard.color = Color("#7CF5FF", 0.85)
	center_anchor.add_child(_death_emblem_shard)

	_death_emblem_outer = ColorRect.new()
	_death_emblem_outer.size = Vector2(32.0, 32.0)
	_death_emblem_outer.position = Vector2(-16.0, -16.0)
	_death_emblem_outer.pivot_offset = Vector2(16.0, 16.0)
	_death_emblem_outer.rotation = PI * 0.25
	_death_emblem_outer.color = Color("#FF3D6E")
	center_anchor.add_child(_death_emblem_outer)

	var mid := ColorRect.new()
	mid.size = Vector2(22.0, 22.0)
	mid.position = Vector2(-11.0, -11.0)
	mid.pivot_offset = Vector2(11.0, 11.0)
	mid.rotation = PI * 0.25
	mid.color = Color("#140E18")
	center_anchor.add_child(mid)

	_death_emblem_inner = ColorRect.new()
	_death_emblem_inner.size = Vector2(12.0, 12.0)
	_death_emblem_inner.position = Vector2(-6.0, -6.0)
	_death_emblem_inner.pivot_offset = Vector2(6.0, 6.0)
	_death_emblem_inner.rotation = PI * 0.25
	_death_emblem_inner.color = Color("#FFC93C")
	center_anchor.add_child(_death_emblem_inner)

	return holder


func _build_death_circuit_rule() -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	row.alignment = BoxContainer.ALIGNMENT_CENTER

	var left_bar := ColorRect.new()
	left_bar.custom_minimum_size = Vector2(0, 2)
	left_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left_bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	left_bar.color = Color("#FF3D6E", 0.45)
	row.add_child(left_bar)

	var node_dot := ColorRect.new()
	node_dot.custom_minimum_size = Vector2(8, 8)
	node_dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	node_dot.pivot_offset = Vector2(4, 4)
	node_dot.rotation = PI * 0.25
	node_dot.color = Color("#FFC93C", 0.9)
	row.add_child(node_dot)

	var right_bar := ColorRect.new()
	right_bar.custom_minimum_size = Vector2(0, 2)
	right_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right_bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	right_bar.color = Color("#FF3D6E", 0.45)
	row.add_child(right_bar)

	return row


func _set_death_time_display(val: float) -> void:
	if is_instance_valid(_death_time_val):
		_death_time_val.text = _format_battle_time(val)


func _set_death_kills_display(val: float) -> void:
	if is_instance_valid(_death_kills_val):
		_death_kills_val.text = str(int(round(val)))


func _set_death_bits_display(val: float) -> void:
	if is_instance_valid(_death_bits_val):
		_death_bits_val.text = str(int(round(val)))


func _set_death_dump_display(pct: float) -> void:
	if is_instance_valid(_death_dump_fill):
		_death_dump_fill.anchor_right = clampf(pct / 100.0, 0.0, 1.0)
	if is_instance_valid(_death_dump_label):
		var shown: int = int(round(pct))
		if shown >= 74:
			_death_dump_label.text = "CORE DUMP: %d%%  [HALTED]" % shown
			_death_dump_label.modulate = Color("#FFC93C")
		else:
			_death_dump_label.text = "CORE DUMP: %d%%  [WRITING...]" % shown
			_death_dump_label.modulate = Color("#FF5D5D")


func _spawn_death_particles() -> void:
	for child in _death_fx_layer.get_children():
		child.queue_free()

	var palette: Array[Color] = [
		Color("#FF3D6E"),
		Color("#FF5D5D"),
		Color("#7CF5FF"),
		Color("#FFC93C"),
	]
	var view_size: Vector2 = _qrf_get_view_size()
	for i in 24:
		var p := ColorRect.new()
		var w: float = randf_range(4.0, 14.0) if i % 3 == 0 else randf_range(4.0, 8.0)
		var h: float = randf_range(2.0, 4.0) if i % 3 == 0 else w
		p.size = Vector2(w, h)
		p.pivot_offset = p.size * 0.5
		p.rotation = PI * 0.25 if i % 4 == 1 else 0.0
		p.color = Color(palette[i % palette.size()], randf_range(0.28, 0.68))
		p.mouse_filter = Control.MOUSE_FILTER_IGNORE
		p.position = Vector2(randf_range(16.0, maxf(view_size.x - 16.0, 60.0)), randf_range(0.0, view_size.y))
		_death_fx_layer.add_child(p)
		_animate_death_particle(p, randf_range(0.0, 1.0))


func _animate_death_particle(p: ColorRect, start_delay: float = 0.0) -> void:
	if not is_instance_valid(p) or not p.is_inside_tree() or not _death_shown:
		return
	var vs: Vector2 = _qrf_get_view_size()
	var duration: float = randf_range(3.6, 6.2)
	var hop_x: float = clampf(p.position.x + randf_range(-28.0, 28.0), 8.0, maxf(vs.x - 16.0, 40.0))

	var tw := p.create_tween().set_pause_mode(Tween.TWEEN_PAUSE_PROCESS).set_parallel(true)
	tw.tween_property(p, "position:y", vs.y + 24.0, duration).set_delay(start_delay).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tw.tween_property(p, "position:x", hop_x, duration * 0.35).set_delay(start_delay)
	tw.chain().tween_callback(func() -> void:
		if not is_instance_valid(p) or not p.is_inside_tree() or not _death_shown:
			return
		var cur_vs: Vector2 = _qrf_get_view_size()
		p.position = Vector2(randf_range(16.0, maxf(cur_vs.x - 16.0, 60.0)), -18.0)
		_animate_death_particle(p, 0.0)
	)


func _start_death_ambient_anims() -> void:
	# Flickering diamond core & drifting fractured shard
	var pulse := _death_emblem_inner.create_tween().set_loops().set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	pulse.tween_property(_death_emblem_inner, "modulate:a", 0.35, 0.14)
	pulse.tween_property(_death_emblem_inner, "modulate:a", 1.0, 0.12)
	pulse.tween_interval(0.55)
	pulse.tween_property(_death_emblem_inner, "modulate:a", 0.5, 0.08)
	pulse.tween_property(_death_emblem_inner, "modulate:a", 1.0, 0.18)
	pulse.parallel().tween_property(_death_emblem_shard, "position", Vector2(16.0, -21.0), 0.7).set_trans(Tween.TRANS_SINE)
	pulse.tween_property(_death_emblem_shard, "position", Vector2(11.0, -17.0), 0.7).set_trans(Tween.TRANS_SINE)

	# Breathing danger edge vignette
	for strip in _death_vignette_rects:
		var vtw := strip.create_tween().set_loops().set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
		vtw.tween_property(strip, "color:a", 0.14, 1.15).set_trans(Tween.TRANS_SINE)
		vtw.tween_property(strip, "color:a", 0.42, 1.15).set_trans(Tween.TRANS_SINE)

	_schedule_death_title_glitch(0.0)


func _schedule_death_title_glitch(delay: float) -> void:
	if not is_instance_valid(self) or not is_inside_tree() or not _death_shown:
		return
	var gtw := create_tween().set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	if delay > 0.0:
		gtw.tween_interval(delay)
	var bursts: int = 5 if delay == 0.0 else 3
	for step in bursts:
		var ox: float = randf_range(2.5, 7.5) * (1.0 if step % 2 == 0 else -1.0)
		var oy: float = randf_range(-2.0, 2.0)
		gtw.tween_property(_death_ghost_cyan, "position", Vector2(-ox, oy), 0.05)
		gtw.parallel().tween_property(_death_ghost_pink, "position", Vector2(ox, -oy), 0.05)
		gtw.parallel().tween_property(_death_ghost_cyan, "modulate:a", 0.62, 0.05)
		gtw.parallel().tween_property(_death_ghost_pink, "modulate:a", 0.62, 0.05)
	gtw.tween_property(_death_ghost_cyan, "position", Vector2(-1.5, 0.0), 0.16)
	gtw.parallel().tween_property(_death_ghost_pink, "position", Vector2(1.5, 0.0), 0.16)
	gtw.parallel().tween_property(_death_ghost_cyan, "modulate:a", 0.24, 0.22)
	gtw.parallel().tween_property(_death_ghost_pink, "modulate:a", 0.24, 0.22)
	gtw.tween_callback(func() -> void:
		_schedule_death_title_glitch(randf_range(2.2, 4.0))
	)


func _show_death_screen() -> void:
	if _death_shown or _victory_shown:
		return
	_death_shown = true
	_death_pending = false
	_death_input_ready = false
	_overlay_box.visible = false
	if _pause_btn != null:
		_pause_btn.visible = false
	_clear_defeat_toast()
	if _unlock_tween != null and _unlock_tween.is_valid():
		_unlock_tween.kill()
	if _unlock_banner != null:
		_unlock_banner.visible = false
	_close_elder_alert(true)
	hide_guard_objective()
	hide_boss_bar()
	AudioManager.stop_bgm(0.45)

	var current_bits: int = maxi(int(_patch.coins), 0) if (_patch != null and is_instance_valid(_patch)) else maxi(_last_coins, 0)
	var hp_lv: int = 0
	var slash_lv: int = 0
	var cd_lv: int = 0
	var gs := get_node_or_null("/root/GameState")
	if gs != null:
		if "hp_upgrade_level" in gs:
			hp_lv = int(gs.hp_upgrade_level)
		if "slash_upgrade_level" in gs:
			slash_lv = int(gs.slash_upgrade_level)
		if "cooldown_upgrade_level" in gs:
			cd_lv = int(gs.cooldown_upgrade_level)

	_death_time_val.text = _format_battle_time(0.0)
	_death_kills_val.text = "0"
	_death_bits_val.text = "0"
	_death_build_val.text = "HP Lv.%d  •  BLADE Lv.%d  •  CD Lv.%d" % [hp_lv, slash_lv, cd_lv]
	_set_death_dump_display(0.0)

	get_tree().paused = true
	_death_box.visible = true
	_death_backdrop.modulate.a = 0.0
	_death_panel.modulate.a = 0.0
	_death_btn_row.modulate.a = 0.0
	_death_hint_label.modulate.a = 0.0
	for tile in _death_stat_tiles:
		tile.modulate.a = 0.0

	_spawn_death_particles()

	# Wait one frame so CenterContainer resolves panel.size for a centered pivot
	await get_tree().process_frame
	if not is_instance_valid(_death_panel) or not is_inside_tree():
		return
	_death_panel.pivot_offset = _death_panel.size * 0.5
	_death_panel.scale = Vector2(0.90, 0.90)

	# Horizontal crimson tear-flash reveal
	var flash_tw := create_tween().set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	flash_tw.tween_property(_death_flash_bar, "color:a", 0.85, 0.09)
	flash_tw.tween_property(_death_flash_bar, "offset_top", -2.0, 0.24)
	flash_tw.parallel().tween_property(_death_flash_bar, "offset_bottom", 2.0, 0.24)
	flash_tw.parallel().tween_property(_death_flash_bar, "color:a", 0.0, 0.24)

	# Backdrop, card snap-in, and staggered stat tiles
	var intro := create_tween().set_pause_mode(Tween.TWEEN_PAUSE_PROCESS).set_parallel(true)
	intro.tween_property(_death_backdrop, "modulate:a", 1.0, 0.30).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	intro.tween_property(_death_panel, "modulate:a", 1.0, 0.26).set_delay(0.06).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	intro.tween_property(_death_panel, "scale", Vector2.ONE, 0.34).set_delay(0.06).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	for i in _death_stat_tiles.size():
		intro.tween_property(_death_stat_tiles[i], "modulate:a", 1.0, 0.20).set_delay(0.18 + float(i) * 0.07)

	# Core dump stalls authentically at 74%
	var dump_tw := create_tween().set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	dump_tw.tween_method(_set_death_dump_display, 0.0, 68.0, 0.42).set_delay(0.12).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	dump_tw.tween_interval(0.14)
	dump_tw.tween_method(_set_death_dump_display, 68.0, 74.0, 0.16)
	dump_tw.parallel().tween_property(_death_dump_fill, "color", Color("#FFC93C"), 0.16)

	# Stat count-ups
	var count_tw := create_tween().set_pause_mode(Tween.TWEEN_PAUSE_PROCESS).set_parallel(true)
	count_tw.tween_method(_set_death_time_display, 0.0, _sector_elapsed, 0.55)\
		.set_delay(0.20).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	count_tw.tween_method(_set_death_kills_display, 0.0, float(_enemies_defeated), 0.55)\
		.set_delay(0.27).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	count_tw.tween_method(_set_death_bits_display, 0.0, float(current_bits), 0.55)\
		.set_delay(0.34).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)

	# Buttons fade in + enable quick retry & focus
	var btn_tw := create_tween().set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	btn_tw.tween_interval(0.38)
	btn_tw.tween_property(_death_btn_row, "modulate:a", 1.0, 0.22)
	btn_tw.parallel().tween_property(_death_hint_label, "modulate:a", 1.0, 0.22)
	btn_tw.tween_callback(func() -> void:
		if not is_instance_valid(self) or not _death_shown:
			return
		_death_input_ready = true
		if is_instance_valid(_death_retry_btn):
			_death_retry_btn.grab_focus()
	)

	_start_death_ambient_anims()


# ==============================================================================
# 4. VICTORY SCREEN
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

	_victory_ghost_cyan = _create_glitch_ghost(VICTORY_TITLE_TEXT, Color("#7CF5FF", 0.55), 34)
	_victory_ghost_pink = _create_glitch_ghost(VICTORY_TITLE_TEXT, Color("#FF3D6E", 0.55), 34)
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


func _create_glitch_ghost(text_value: String, tint: Color, font_size: int) -> Label:
	var ghost := Label.new()
	ghost.text = text_value
	ghost.set_anchors_preset(Control.PRESET_FULL_RECT)
	ghost.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	ghost.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	ghost.show_behind_parent = true
	ghost.modulate = tint
	ghost.add_theme_font_size_override("font_size", font_size)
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


func _on_retry_pressed() -> void:
	if _qrf_retrying:
		return
	var tree := get_tree()
	if tree == null:
		return

	_qrf_retrying = true
	_death_input_ready = false
	tree.paused = false

	var gs := get_node_or_null("/root/GameState")
	if gs != null and gs.has_method("clear_active_checkpoint"):
		gs.clear_active_checkpoint()
	if gs != null and gs.has_method("clear_health_shards"):
		gs.clear_health_shards()

	call_deferred("_qrf_execute_reload")


func _on_victory_rematch_pressed() -> void:
	if _qrf_retrying:
		return
	var tree := get_tree()
	if tree == null:
		return
	_qrf_retrying = true
	tree.paused = false
	var gs := get_node_or_null("/root/GameState")
	if gs != null and gs.has_method("rollback_uncommitted"):
		gs.rollback_uncommitted()
	if gs != null and gs.has_method("clear_health_shards"):
		gs.clear_health_shards()
	var current_path: String = ""
	if tree.current_scene != null:
		current_path = tree.current_scene.scene_file_path
	if not current_path.is_empty() and gs != null and gs.has_method("transition_to_scene"):
		gs.transition_to_scene(current_path, 0, true)
	else:
		call_deferred("_qrf_execute_reload")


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
	var view_size: Vector2 = _qrf_get_view_size()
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
		var vs: Vector2 = _qrf_get_view_size()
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
	if _victory_shown or _death_shown:
		return
	_death_pending = false
	_victory_shown = true
	_overlay_box.visible = false
	_pause_btn.visible = false
	_clear_defeat_toast()
	if _unlock_tween != null and _unlock_tween.is_valid():
		_unlock_tween.kill()
	if _unlock_banner != null:
		_unlock_banner.visible = false
	_close_elder_alert(true)
	hide_guard_objective()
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
	_victory_upgrades_val.text = "HP Lv.%d  •  BLADE Lv.%d  •  CD Lv.%d" % [hp_lv, slash_lv, cd_lv]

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
# 4B. ELDER ROOT GUARD ALERT DIALOGUE & OBJECTIVE BANNER
# ==============================================================================
func _build_guard_alert_banner() -> void:
	_guard_banner = PanelContainer.new()
	_guard_banner.visible = false
	_guard_banner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_guard_banner.anchor_left = 0.5
	_guard_banner.anchor_right = 0.5
	_guard_banner.anchor_top = 0.0
	_guard_banner.anchor_bottom = 0.0
	_guard_banner.offset_left = -290.0
	_guard_banner.offset_right = 290.0
	_guard_banner.offset_top = 18.0
	_guard_banner.offset_bottom = 90.0

	_guard_banner_style = StyleBoxFlat.new()
	_guard_banner_style.bg_color = Color("#181022", 0.95)
	_guard_banner_style.border_color = Color("#FF3D6E")
	_guard_banner_style.set_border_width_all(3)
	_guard_banner_style.set_corner_radius_all(10)
	_guard_banner_style.shadow_color = Color("#FF3D6E", 0.35)
	_guard_banner_style.shadow_size = 14
	_guard_banner_style.shadow_offset = Vector2.ZERO
	_guard_banner_style.content_margin_left = 18
	_guard_banner_style.content_margin_right = 18
	_guard_banner_style.content_margin_top = 10
	_guard_banner_style.content_margin_bottom = 10
	_guard_banner.add_theme_stylebox_override("panel", _guard_banner_style)
	add_child(_guard_banner)

	var vbox := VBoxContainer.new()
	vbox.alignment = BoxContainer.ALIGNMENT_CENTER
	vbox.add_theme_constant_override("separation", 3)
	_guard_banner.add_child(vbox)

	_guard_banner_title = Label.new()
	_guard_banner_title.text = "⚠ PATCH THE GUARDS TO SUMMON LORD GLITCH"
	_guard_banner_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_guard_banner_title.add_theme_color_override("font_color", Color("#FFE14D"))
	_guard_banner_title.add_theme_font_size_override("font_size", 17)
	vbox.add_child(_guard_banner_title)

	_guard_banner_sub = Label.new()
	_guard_banner_sub.text = "GUARDS REMAINING: --"
	_guard_banner_sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_guard_banner_sub.add_theme_color_override("font_color", Color("#F8FAFC"))
	_guard_banner_sub.add_theme_font_size_override("font_size", 13)
	vbox.add_child(_guard_banner_sub)


func show_guard_objective(remaining: int) -> void:
	if _victory_shown or _death_shown or _death_pending or _guard_banner == null:
		return
	if _guard_banner_fade_tween != null and _guard_banner_fade_tween.is_valid():
		_guard_banner_fade_tween.kill()
	_guard_banner_active = true
	_guard_banner.visible = true
	_guard_banner.modulate = Color.WHITE
	_guard_banner_title.text = "⚠ PATCH THE GUARDS TO SUMMON LORD GLITCH"
	_guard_banner_title.add_theme_color_override("font_color", Color("#FFE14D"))
	_guard_banner_style.bg_color = Color("#181022", 0.95)
	_guard_banner_style.border_color = Color("#FF3D6E")
	_guard_banner_style.shadow_color = Color("#FF3D6E", 0.35)
	update_guard_objective(remaining)

	if _guard_banner_pulse_tween != null and _guard_banner_pulse_tween.is_valid():
		_guard_banner_pulse_tween.kill()
	_guard_banner_pulse_tween = create_tween().set_loops().set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	_guard_banner_pulse_tween.tween_property(_guard_banner_style, "border_color", Color("#FFE14D"), 0.45)
	_guard_banner_pulse_tween.tween_property(_guard_banner_style, "border_color", Color("#FF3D6E"), 0.45)


func update_guard_objective(remaining: int) -> void:
	if _guard_banner == null or not _guard_banner_active:
		return
	var count: int = maxi(remaining, 0)
	var noun: String = "GUARD" if count == 1 else "GUARDS"
	_guard_banner_sub.text = "%d %s REMAINING  •  LORD GLITCH IS HIDDEN" % [count, noun]
	_guard_banner.modulate = Color(1.45, 1.35, 1.0, 1.0)
	var flash_tw := create_tween().set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	flash_tw.tween_property(_guard_banner, "modulate", Color.WHITE, 0.22)


func complete_guard_objective() -> void:
	if _guard_banner == null:
		return
	_guard_banner_active = false
	if _guard_banner_pulse_tween != null and _guard_banner_pulse_tween.is_valid():
		_guard_banner_pulse_tween.kill()
	if _guard_banner_fade_tween != null and _guard_banner_fade_tween.is_valid():
		_guard_banner_fade_tween.kill()
	_guard_banner.visible = true
	_guard_banner.modulate = Color.WHITE
	_guard_banner_title.text = "✓ ALL GUARDS PATCHED!"
	_guard_banner_title.add_theme_color_override("font_color", Color("#7CF5FF"))
	_guard_banner_sub.text = "LORD GLITCH IS REAPPEARING — GET READY!"
	_guard_banner_style.bg_color = Color("#10202C", 0.96)
	_guard_banner_style.border_color = Color("#7CF5FF")
	_guard_banner_style.shadow_color = Color("#7CF5FF", 0.35)
	_guard_banner_fade_tween = create_tween()
	_guard_banner_fade_tween.tween_interval(2.0)
	_guard_banner_fade_tween.tween_property(_guard_banner, "modulate:a", 0.0, 0.45)
	_guard_banner_fade_tween.tween_callback(func() -> void:
		if is_instance_valid(_guard_banner):
			_guard_banner.visible = false
	)


func hide_guard_objective() -> void:
	_guard_banner_active = false
	if _guard_banner_pulse_tween != null and _guard_banner_pulse_tween.is_valid():
		_guard_banner_pulse_tween.kill()
	if _guard_banner_fade_tween != null and _guard_banner_fade_tween.is_valid():
		_guard_banner_fade_tween.kill()
	if _guard_banner != null:
		_guard_banner.visible = false


func _build_elder_alert_overlay() -> void:
	_elder_alert_keycap_regex.compile("\\[[^\\[\\]]+\\]")

	_elder_alert_overlay = Control.new()
	_elder_alert_overlay.visible = false
	_elder_alert_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	_elder_alert_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_elder_alert_overlay)

	_elder_alert_dim = ColorRect.new()
	_elder_alert_dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	_elder_alert_dim.color = Color("#060912", 0.76)
	_elder_alert_dim.mouse_filter = Control.MOUSE_FILTER_STOP
	_elder_alert_overlay.add_child(_elder_alert_dim)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_elder_alert_overlay.add_child(center)

	_elder_alert_card = PanelContainer.new()
	_elder_alert_card.custom_minimum_size = Vector2(880, 0)
	_elder_alert_card_style = StyleBoxFlat.new()
	_elder_alert_card_style.bg_color = Color("#111726", 0.98)
	_elder_alert_card_style.border_color = Color("#FFC93C")
	_elder_alert_card_style.set_border_width_all(4)
	_elder_alert_card_style.set_corner_radius_all(14)
	_elder_alert_card_style.shadow_color = Color("#FF3D6E", 0.40)
	_elder_alert_card_style.shadow_size = 24
	_elder_alert_card_style.shadow_offset = Vector2.ZERO
	_elder_alert_card_style.content_margin_left = 22
	_elder_alert_card_style.content_margin_right = 24
	_elder_alert_card_style.content_margin_top = 18
	_elder_alert_card_style.content_margin_bottom = 18
	_elder_alert_card.add_theme_stylebox_override("panel", _elder_alert_card_style)
	center.add_child(_elder_alert_card)

	var outer_hbox := HBoxContainer.new()
	outer_hbox.add_theme_constant_override("separation", 20)
	_elder_alert_card.add_child(outer_hbox)

	var portrait_box := PanelContainer.new()
	portrait_box.custom_minimum_size = Vector2(132, 132)
	portrait_box.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var port_style := StyleBoxFlat.new()
	port_style.bg_color = Color("#1A2438")
	port_style.border_color = Color("#7CF5FF")
	port_style.set_border_width_all(2)
	port_style.set_corner_radius_all(10)
	port_style.set_content_margin_all(6)
	portrait_box.add_theme_stylebox_override("panel", port_style)
	outer_hbox.add_child(portrait_box)

	if ResourceLoader.exists(ELDER_ALERT_PORTRAIT_PATH):
		var tr := TextureRect.new()
		tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		var atlas := AtlasTexture.new()
		atlas.atlas = load(ELDER_ALERT_PORTRAIT_PATH) as Texture2D
		atlas.region = Rect2(0, 0, 512, 512)
		tr.texture = atlas
		portrait_box.add_child(tr)

	var right_vbox := VBoxContainer.new()
	right_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right_vbox.add_theme_constant_override("separation", 12)
	outer_hbox.add_child(right_vbox)

	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 10)
	right_vbox.add_child(header)

	var name_lbl := Label.new()
	name_lbl.text = "ELDER ROOT"
	name_lbl.add_theme_font_size_override("font_size", 22)
	name_lbl.add_theme_color_override("font_color", Color("#7CF5FF"))
	header.add_child(name_lbl)

	var badge_pill := PanelContainer.new()
	var bp_style := StyleBoxFlat.new()
	bp_style.bg_color = Color("#341020")
	bp_style.border_color = Color("#FF3D6E")
	bp_style.set_border_width_all(2)
	bp_style.set_corner_radius_all(6)
	bp_style.content_margin_left = 10
	bp_style.content_margin_right = 10
	bp_style.content_margin_top = 3
	bp_style.content_margin_bottom = 3
	badge_pill.add_theme_stylebox_override("panel", bp_style)
	header.add_child(badge_pill)

	var badge_lbl := Label.new()
	badge_lbl.text = "⚠ URGENT // GAME PAUSED"
	badge_lbl.add_theme_font_size_override("font_size", 13)
	badge_lbl.add_theme_color_override("font_color", Color("#FFE14D"))
	badge_pill.add_child(badge_lbl)

	var header_spacer := Control.new()
	header_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(header_spacer)

	_elder_alert_counter = Label.new()
	_elder_alert_counter.add_theme_font_size_override("font_size", 14)
	_elder_alert_counter.add_theme_color_override("font_color", Color("#9CB3C9"))
	header.add_child(_elder_alert_counter)

	var div := ColorRect.new()
	div.custom_minimum_size = Vector2(0, 2)
	div.color = Color("#FFC93C", 0.55)
	right_vbox.add_child(div)

	_elder_alert_text = RichTextLabel.new()
	_elder_alert_text.bbcode_enabled = false
	_elder_alert_text.fit_content = true
	_elder_alert_text.scroll_active = false
	_elder_alert_text.custom_minimum_size = Vector2(0, 74)
	_elder_alert_text.add_theme_font_size_override("normal_font_size", 21)
	_elder_alert_text.add_theme_font_size_override("bold_font_size", 21)
	_elder_alert_text.add_theme_color_override("default_color", Color("#F8FAFC"))
	right_vbox.add_child(_elder_alert_text)

	var footer := HBoxContainer.new()
	footer.alignment = BoxContainer.ALIGNMENT_CENTER
	right_vbox.add_child(footer)

	_elder_alert_dots = HBoxContainer.new()
	_elder_alert_dots.add_theme_constant_override("separation", 6)
	footer.add_child(_elder_alert_dots)

	var footer_spacer := Control.new()
	footer_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	footer.add_child(footer_spacer)

	var esc_hint := Label.new()
	esc_hint.text = "[Esc] Close   "
	esc_hint.add_theme_font_size_override("font_size", 13)
	esc_hint.add_theme_color_override("font_color", Color("#94A3B8"))
	footer.add_child(esc_hint)

	_elder_alert_btn = Button.new()
	_elder_alert_btn.focus_mode = Control.FOCUS_NONE
	_elder_alert_btn.add_theme_font_size_override("font_size", 15)
	_elder_alert_btn.add_theme_color_override("font_color", Color("#111726"))
	_elder_alert_btn.add_theme_color_override("font_hover_color", Color("#111726"))
	_elder_alert_btn.add_theme_color_override("font_pressed_color", Color("#111726"))
	var btn_sb := StyleBoxFlat.new()
	btn_sb.bg_color = Color("#FFC93C")
	btn_sb.set_corner_radius_all(6)
	btn_sb.content_margin_left = 14
	btn_sb.content_margin_right = 14
	btn_sb.content_margin_top = 6
	btn_sb.content_margin_bottom = 6
	_elder_alert_btn.add_theme_stylebox_override("normal", btn_sb)
	var btn_hover := btn_sb.duplicate() as StyleBoxFlat
	btn_hover.bg_color = Color("#FFE14D")
	_elder_alert_btn.add_theme_stylebox_override("hover", btn_hover)
	_elder_alert_btn.add_theme_stylebox_override("pressed", btn_hover)
	_elder_alert_btn.pressed.connect(func() -> void:
		if _elder_alert_input_lock <= 0.0:
			_advance_elder_alert()
	)
	footer.add_child(_elder_alert_btn)


func show_elder_guard_alert(remaining_guards: int) -> void:
	if _victory_shown or _death_shown or _death_pending or _elder_alert_active:
		return
	if _elder_alert_overlay == null:
		return
	var count: int = maxi(remaining_guards, 1)
	var guard_word: String = "guard" if count == 1 else "guards"
	_elder_alert_lines = [
		"Hold on, Patch! Lord Glitch vanished behind his shield and summoned reinforcements—%d %s stand in the Citadel!" % [count, guard_word],
		"Patch and defeat ALL %d %s with [J], [K], or [L] to shatter the barrier and force Lord Glitch to reappear!" % [count, guard_word],
	]
	_elder_alert_idx = 0
	_elder_alert_active = true
	_elder_alert_input_lock = 0.30
	_elder_alert_prev_paused = get_tree().paused
	get_tree().paused = true
	_overlay_box.visible = false
	AudioManager.set_bgm_volume(-8.0, 0.18)

	_elder_alert_overlay.visible = true
	_elder_alert_dim.modulate.a = 0.0
	_elder_alert_card.modulate.a = 0.0
	var intro := create_tween().set_pause_mode(Tween.TWEEN_PAUSE_PROCESS).set_parallel(true)
	intro.tween_property(_elder_alert_dim, "modulate:a", 1.0, 0.18)
	intro.tween_property(_elder_alert_card, "modulate:a", 1.0, 0.20)

	if _elder_alert_pulse_tween != null and _elder_alert_pulse_tween.is_valid():
		_elder_alert_pulse_tween.kill()
	_elder_alert_pulse_tween = create_tween().set_loops().set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	_elder_alert_pulse_tween.tween_property(_elder_alert_card_style, "border_color", Color("#FF3D6E"), 0.50)
	_elder_alert_pulse_tween.tween_property(_elder_alert_card_style, "border_color", Color("#FFC93C"), 0.50)

	_show_elder_alert_line()


func _advance_elder_alert() -> void:
	if not _elder_alert_active:
		return
	if _elder_alert_typing:
		if _elder_alert_type_tween != null and _elder_alert_type_tween.is_valid():
			_elder_alert_type_tween.kill()
		_elder_alert_text.visible_ratio = 1.0
		_elder_alert_typing = false
		_elder_alert_btn.modulate.a = 1.0
		return
	_elder_alert_idx += 1
	if _elder_alert_idx >= _elder_alert_lines.size():
		_close_elder_alert()
	else:
		_show_elder_alert_line()


func _show_elder_alert_line() -> void:
	AudioManager.play_sfx("dialogue_blip", -2.0, 1.0, 0.05)
	_elder_alert_counter.text = "%d / %d" % [_elder_alert_idx + 1, _elder_alert_lines.size()]
	for c in _elder_alert_dots.get_children():
		c.queue_free()
	for i in _elder_alert_lines.size():
		var dot := ColorRect.new()
		dot.custom_minimum_size = Vector2(22 if i == _elder_alert_idx else 8, 6)
		dot.color = Color("#FFC93C") if i == _elder_alert_idx else Color("#3B4C66")
		_elder_alert_dots.add_child(dot)

	var is_last: bool = _elder_alert_idx == _elder_alert_lines.size() - 1
	_elder_alert_btn.text = "[E] / [SPACE] RESUME FIGHT" if is_last else "[E] / [SPACE] NEXT  ▸"

	var line: String = _elder_alert_lines[_elder_alert_idx]
	_set_elder_alert_text(line)
	_elder_alert_text.visible_ratio = 0.0

	if _elder_alert_type_tween != null and _elder_alert_type_tween.is_valid():
		_elder_alert_type_tween.kill()
	_elder_alert_typing = true
	_elder_alert_blip_timer = 0.0
	_elder_alert_btn.modulate.a = 0.55

	var duration: float = clampf(float(maxi(line.length(), 1)) / 52.0, 0.30, 1.80)
	_elder_alert_type_tween = create_tween().set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	_elder_alert_type_tween.tween_property(_elder_alert_text, "visible_ratio", 1.0, duration)
	_elder_alert_type_tween.tween_callback(func() -> void:
		_elder_alert_typing = false
		_elder_alert_btn.modulate.a = 1.0
	)


func _set_elder_alert_text(raw: String) -> void:
	_elder_alert_text.clear()
	var cursor: int = 0
	for m in _elder_alert_keycap_regex.search_all(raw):
		var start: int = m.get_start()
		var token: String = m.get_string()
		if start > cursor:
			_elder_alert_text.add_text(raw.substr(cursor, start - cursor))
		if token.to_upper() in ELDER_ALERT_KEYCAPS:
			_elder_alert_text.push_bold()
			_elder_alert_text.push_color(Color("#FFC93C"))
			_elder_alert_text.add_text(token)
			_elder_alert_text.pop()
			_elder_alert_text.pop()
		else:
			_elder_alert_text.add_text(token)
		cursor = m.get_end()
	if cursor < raw.length():
		_elder_alert_text.add_text(raw.substr(cursor))


func _close_elder_alert(force_silent: bool = false) -> void:
	if not _elder_alert_active:
		return
	if _elder_alert_type_tween != null and _elder_alert_type_tween.is_valid():
		_elder_alert_type_tween.kill()
	if _elder_alert_pulse_tween != null and _elder_alert_pulse_tween.is_valid():
		_elder_alert_pulse_tween.kill()
	_elder_alert_typing = false
	_elder_alert_active = false
	_elder_alert_idx = 0
	if _elder_alert_overlay != null:
		_elder_alert_overlay.visible = false
	if not force_silent:
		AudioManager.play_sfx("ui_click", -3.0, 1.0, 0.03)
		AudioManager.set_bgm_volume(0.0, 0.25)
	if not _victory_shown and not _death_shown:
		var tree := get_tree()
		if tree != null:
			tree.paused = _elder_alert_prev_paused


# ==============================================================================
# 5. SIGNAL HANDLERS, ENEMY HOOKS & NAVIGATION
# ==============================================================================
func _return_to_main_menu() -> void:
	if _qrf_retrying:
		return
	var tree := get_tree()
	if tree == null:
		return
	_qrf_retrying = true
	tree.paused = false
	var gs := get_node_or_null("/root/GameState")
	if gs != null and gs.has_method("rollback_uncommitted"):
		gs.rollback_uncommitted()
	if gs != null and gs.has_method("clear_health_shards"):
		gs.clear_health_shards()
	if gs != null and gs.has_method("transition_to_scene"):
		gs.transition_to_scene(main_menu_path, 0, false)
	else:
		call_deferred("_qrf_execute_change_scene", main_menu_path)


func _on_health_changed(current_hp: int, max_hp: int) -> void:
	if current_hp >= max_hp and _health_shards > 0:
		_health_shards = 0
		var gs := get_node_or_null("/root/GameState")
		if gs != null and gs.has_method("clear_health_shards"):
			gs.clear_health_shards(_patch)
		elif _patch != null and is_instance_valid(_patch):
			_patch.set_meta("health_shards", 0)
	_rebuild_hp_bar(current_hp, max_hp)


func _on_health_shards_changed(current_shards: int, _per_hp: int) -> void:
	_shards_per_hp = SHARDS_PER_HP
	_health_shards = maxi(current_shards, 0) % _shards_per_hp
	var cur_hp: int = int(_patch.hp) if (_patch != null and is_instance_valid(_patch)) else _last_hp
	var max_hp_val: int = int(_patch.max_hp) if (_patch != null and is_instance_valid(_patch)) else _last_max_hp
	_rebuild_hp_bar(cur_hp, max_hp_val)


func _rebuild_hp_bar(current_hp: int, max_hp: int) -> void:
	_last_hp = current_hp
	_last_max_hp = max_hp
	if _hp_row == null:
		return
	for child in _hp_row.get_children():
		child.queue_free()
	for i in max_hp:
		var pip := ColorRect.new()
		pip.custom_minimum_size = Vector2(24, 14)
		pip.color = Color("#FF5D5D") if i < current_hp else Color("#1F2937")
		_hp_row.add_child(pip)
		if i == current_hp and current_hp < max_hp and _health_shards > 0:
			var ratio: float = clampf(float(_health_shards) / float(maxi(_shards_per_hp, 1)), 0.0, 1.0)
			var fill := ColorRect.new()
			fill.anchor_left = 0.0
			fill.anchor_top = 0.0
			fill.anchor_right = ratio
			fill.anchor_bottom = 1.0
			fill.offset_left = 0.0
			fill.offset_top = 0.0
			fill.offset_right = 0.0
			fill.offset_bottom = 0.0
			fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
			fill.color = Color("#4ADE80")
			pip.add_child(fill)

	if _shard_label != null:
		var show_shards: bool = current_hp < max_hp and _health_shards > 0
		_shard_label.visible = show_shards
		if show_shards:
			_shard_label.text = "%d/%d" % [_health_shards, _shards_per_hp]


func _on_coins_changed(amount: int) -> void:
	if _coins_label == null:
		return
	_coins_label.text = "Bits: %d" % amount
	if _last_coins >= 0 and amount > _last_coins:
		if _coins_flash_tween != null and _coins_flash_tween.is_valid():
			_coins_flash_tween.kill()
		_coins_label.modulate = Color("#FFC93C")
		_coins_flash_tween = create_tween()
		_coins_flash_tween.tween_property(_coins_label, "modulate", Color.WHITE, 0.28)
	_last_coins = amount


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


func _hook_existing_enemies() -> void:
	var tree := get_tree()
	if tree == null:
		return
	for enemy in tree.get_nodes_in_group("enemy"):
		_connect_enemy(enemy)


func _on_node_added(node: Node) -> void:
	_connect_enemy(node)


func _connect_enemy(node: Node) -> void:
	if node == null or not is_instance_valid(node):
		return
	if node.has_signal("defeated") and not node.is_connected("defeated", _on_enemy_defeated):
		node.connect("defeated", _on_enemy_defeated)
	if node.has_signal("loot_dropped") and not node.is_connected("loot_dropped", _on_enemy_loot_dropped):
		node.connect("loot_dropped", _on_enemy_loot_dropped)


func _on_enemy_loot_dropped(amount: int, _world_pos: Vector2) -> void:
	if amount <= 0:
		return
	_bits_dropped_total += amount
	_pending_drop_amount = amount


func _on_enemy_defeated(enemy_name: String, _world_pos: Vector2) -> void:
	if _death_shown or _death_pending:
		return
	_enemies_defeated += 1
	if _kills_label != null:
		_kills_label.text = "Bugs Fixed: %d" % _enemies_defeated
	var drop_note: String = ""
	if _pending_drop_amount > 0:
		drop_note = " (+%d Bit%s)" % [_pending_drop_amount, "s" if _pending_drop_amount != 1 else ""]
		_pending_drop_amount = 0
	_show_defeat_toast("%s fixed%s" % [enemy_name, drop_note], Color("#FFC93C") if not drop_note.is_empty() else Color("#7CF5FF"))


func _show_defeat_toast(text: String, accent: Color) -> void:
	if _victory_shown or _death_shown or _death_pending or _defeat_toast == null:
		return
	if _defeat_toast_tween != null and _defeat_toast_tween.is_valid():
		_defeat_toast_tween.kill()
	_defeat_toast.text = text
	_defeat_toast.modulate = accent
	_defeat_toast.modulate.a = 0.0
	_defeat_toast.visible = true
	_defeat_toast_tween = create_tween()
	_defeat_toast_tween.tween_property(_defeat_toast, "modulate:a", 1.0, 0.14)
	_defeat_toast_tween.tween_interval(1.6)
	_defeat_toast_tween.tween_property(_defeat_toast, "modulate:a", 0.0, 0.35)
	_defeat_toast_tween.tween_callback(func() -> void:
		if is_instance_valid(_defeat_toast):
			_defeat_toast.visible = false
	)


func _clear_defeat_toast() -> void:
	if _defeat_toast_tween != null and _defeat_toast_tween.is_valid():
		_defeat_toast_tween.kill()
	if _defeat_toast != null:
		_defeat_toast.visible = false


func _qrf_execute_reload() -> void:
	var tree := get_tree()
	if tree == null:
		_qrf_retrying = false
		return
	var err: Error = tree.reload_current_scene()
	if err != OK:
		_qrf_retrying = false
		if _death_shown:
			_death_input_ready = true
		push_error("HUD: reload_current_scene() failed with error %d" % err)


func _qrf_mark_input_handled() -> void:
	if not is_inside_tree():
		return
	var vp := get_viewport()
	if vp != null:
		vp.set_input_as_handled()


func _qrf_execute_change_scene(scene_path: String) -> void:
	var tree := get_tree()
	if tree == null:
		_qrf_retrying = false
		return
	var err: Error = tree.change_scene_to_file(scene_path)
	if err != OK:
		_qrf_retrying = false
		push_error("HUD: change_scene_to_file(%s) failed with error %d" % [scene_path, err])


func _qrf_get_view_size() -> Vector2:
	if is_inside_tree():
		var vp := get_viewport()
		if vp != null:
			return vp.get_visible_rect().size
	return Vector2(1152.0, 648.0)
