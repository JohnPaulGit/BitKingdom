@tool
extends EditorScript

const BACKUP_ROOT: String = "res://_patch_backup_elder_guard_alert/"

var _updated_files: Array[String] = []
var _unchanged_files: Array[String] = []
var _missing_files: Array[String] = []


func _run() -> void:
	_updated_files.clear()
	_unchanged_files.clear()
	_missing_files.clear()

	print("==================================================================")
	print(" BitKingdom Patcher #4: Boss 250 HP + Paused Elder Root Alert")
	print("==================================================================")

	_patch_lord_glitch_gd()
	_patch_level_controller_gd()
	_patch_level4_tscn()
	_patch_hud_gd()

	var fs := EditorInterface.get_resource_filesystem()
	if fs != null and not fs.is_scanning():
		fs.scan()

	print("------------------------------------------------------------------")
	print("Updated (%d):   %s" % [_updated_files.size(), ", ".join(_updated_files)])
	if not _unchanged_files.is_empty():
		print("Unchanged (%d): %s" % [_unchanged_files.size(), ", ".join(_unchanged_files)])
	if not _missing_files.is_empty():
		push_warning("Missing (%d): %s" % [_missing_files.size(), ", ".join(_missing_files)])
	print("Backups saved:  %s" % BACKUP_ROOT)
	print("NEXT STEP:      Project -> Reload Current Project")
	print("==================================================================")


# ==============================================================================
# 1. LORD GLITCH: SET max_hp = 250 + EMIT GUARD PHASE SIGNALS
# ==============================================================================
func _patch_lord_glitch_gd() -> void:
	var path := "res://Enemy/LordGlitch.gd"
	var text := _read_norm(path)
	if text.is_empty():
		return
	var orig := text

	# 1a. Lower boss max_hp to 250 (Phase 2 triggers at 50% = 125 HP)
	var lines: PackedStringArray = text.split("\n")
	for i in lines.size():
		if lines[i].strip_edges().begins_with("@export var max_hp:"):
			lines[i] = "@export var max_hp: int = 250"
	text = "\n".join(lines)

	# 1b. Add guard-phase signals
	text = _replace_once(
		path, text,
		"signal defeated(boss_position: Vector2)",
		"signal defeated(boss_position: Vector2)\nsignal guards_phase_started(remaining_guards: int)\nsignal guards_count_changed(remaining_guards: int)\nsignal guards_cleared",
		"signal guards_phase_started(",
		"guard phase signals"
	)

	# 1c. Track whether the Elder Root alert has already fired this guard phase
	text = _replace_once(
		path, text,
		"var _last_guard_count: int = -1",
		"var _last_guard_count: int = -1\nvar _guard_alert_emitted: bool = false",
		"var _guard_alert_emitted: bool = false",
		"guard alert tracking flag"
	)

	# 1d. Reset alert flag on entering WAIT_FOR_GUARDS
	text = _replace_once(
		path, text,
		"\t\t\t_last_guard_count = -1\n\t\t\tvisible = false",
		"\t\t\t_last_guard_count = -1\n\t\t\t_guard_alert_emitted = false\n\t\t\tvisible = false",
		"\t\t\t_guard_alert_emitted = false",
		"reset guard alert flag"
	)

	# 1e. Emit start after deferred Phase 2 summons spawn, update on kills, emit cleared
	var old_wait_block := """\t\tState.WAIT_FOR_GUARDS:
\t\t\tvelocity = Vector2.ZERO
\t\t\tif _pending_guard_spawns > 0:
\t\t\t\treturn
\t\t\tvar remaining: int = _count_living_guards()
\t\t\tif remaining <= 0:
\t\t\t\t_reappear_after_guards()
\t\t\t\treturn
\t\t\t_guard_callout_timer -= delta
\t\t\tif _last_guard_count == -1:
\t\t\t\t_last_guard_count = remaining
\t\t\telif remaining != _last_guard_count or _guard_callout_timer <= 0.0:
\t\t\t\t_last_guard_count = remaining
\t\t\t\t_guard_callout_timer = 2.8
\t\t\t\tvar msg: String = "GUARDS LEFT: %d" % remaining
\t\t\t\tvar pos: Vector2 = (_patch.global_position if (_patch != null and is_instance_valid(_patch)) else _home_pos) + Vector2(-140.0, -108.0)
\t\t\t\t_spawn_callout_at(pos, msg, Color("#FFE14D"))"""

	var new_wait_block := """\t\tState.WAIT_FOR_GUARDS:
\t\t\tvelocity = Vector2.ZERO
\t\t\tif _pending_guard_spawns > 0:
\t\t\t\treturn
\t\t\tvar remaining: int = _count_living_guards()
\t\t\tif remaining <= 0:
\t\t\t\tif _guard_alert_emitted:
\t\t\t\t\tguards_cleared.emit()
\t\t\t\t_reappear_after_guards()
\t\t\t\treturn
\t\t\tif not _guard_alert_emitted:
\t\t\t\t_guard_alert_emitted = true
\t\t\t\t_last_guard_count = remaining
\t\t\t\t_guard_callout_timer = 2.8
\t\t\t\tguards_phase_started.emit(remaining)
\t\t\t\tguards_count_changed.emit(remaining)
\t\t\t\treturn
\t\t\t_guard_callout_timer -= delta
\t\t\tvar count_changed: bool = remaining != _last_guard_count
\t\t\tif count_changed or _guard_callout_timer <= 0.0:
\t\t\t\t_last_guard_count = remaining
\t\t\t\t_guard_callout_timer = 2.8
\t\t\t\tif count_changed:
\t\t\t\t\tguards_count_changed.emit(remaining)
\t\t\t\tvar msg: String = "GUARDS LEFT: %d" % remaining
\t\t\t\tvar pos: Vector2 = (_patch.global_position if (_patch != null and is_instance_valid(_patch)) else _home_pos) + Vector2(-140.0, -108.0)
\t\t\t\t_spawn_callout_at(pos, msg, Color("#FFE14D"))"""

	text = _replace_once(
		path, text,
		old_wait_block,
		new_wait_block,
		"guards_phase_started.emit(remaining)",
		"WAIT_FOR_GUARDS signal emissions"
	)

	_write_if_changed(path, orig, text)


# ==============================================================================
# 2. LEVEL CONTROLLER: CONNECT GUARD PHASE SIGNALS TO HUD
# ==============================================================================
func _patch_level_controller_gd() -> void:
	var path := "res://Levels/LevelController.gd"
	var text := _read_norm(path)
	if text.is_empty():
		return
	var orig := text

	text = _replace_once(
		path, text,
		"\tif _boss.has_signal(\"defeated\"):\n\t\t_boss.defeated.connect(_on_boss_defeated)",
		"\tif _boss.has_signal(\"defeated\"):\n\t\t_boss.defeated.connect(_on_boss_defeated)\n\tif _boss.has_signal(\"guards_phase_started\"):\n\t\t_boss.guards_phase_started.connect(_on_boss_guards_phase_started)\n\tif _boss.has_signal(\"guards_count_changed\"):\n\t\t_boss.guards_count_changed.connect(_on_boss_guards_count_changed)\n\tif _boss.has_signal(\"guards_cleared\"):\n\t\t_boss.guards_cleared.connect(_on_boss_guards_cleared)",
		"guards_phase_started.connect(",
		"connect boss guard signals"
	)

	var guard_handlers := """func _on_boss_guards_phase_started(remaining: int) -> void:
\tif _victory_triggered or (_patch != null and _patch.is_dead):
\t\treturn
\tif _hud != null and _hud.has_method("show_guard_objective"):
\t\t_hud.show_guard_objective(remaining)
\tif _hud != null and _hud.has_method("show_elder_guard_alert"):
\t\t_hud.show_elder_guard_alert(remaining)


func _on_boss_guards_count_changed(remaining: int) -> void:
\tif _victory_triggered:
\t\treturn
\tif _hud != null and _hud.has_method("update_guard_objective"):
\t\t_hud.update_guard_objective(remaining)


func _on_boss_guards_cleared() -> void:
\tif _hud != null and _hud.has_method("complete_guard_objective"):
\t\t_hud.complete_guard_objective()


"""

	text = _replace_once(
		path, text,
		"func _on_boss_defeated(boss_pos: Vector2) -> void:",
		guard_handlers + "func _on_boss_defeated(boss_pos: Vector2) -> void:",
		"func _on_boss_guards_phase_started(",
		"boss guard handlers"
	)

	text = _replace_once(
		path, text,
		"\t_victory_triggered = true\n\t_boss_fight_active = false",
		"\t_victory_triggered = true\n\t_boss_fight_active = false\n\tif _hud != null and _hud.has_method(\"hide_guard_objective\"):\n\t\t_hud.hide_guard_objective()",
		"hide_guard_objective()",
		"clear guard banner on boss defeat"
	)

	_write_if_changed(path, orig, text)


# ==============================================================================
# 3. LEVEL 4 SCENE: UPDATE ANY EXISTING LordGlitch max_hp OVERRIDE TO 250
# ==============================================================================
func _patch_level4_tscn() -> void:
	var path := "res://Levels/Level4_KernelCitadel.tscn"
	var text := _read_norm(path)
	if text.is_empty():
		return
	var orig := text

	var lines: PackedStringArray = text.split("\n")
	var out_lines := PackedStringArray()
	var in_boss_node: bool = false

	for line in lines:
		if line.begins_with("["):
			in_boss_node = line.begins_with('[node name="LordGlitch"')
			out_lines.append(line)
			continue
		if in_boss_node and line.begins_with("max_hp = "):
			out_lines.append("max_hp = 250")
			continue
		out_lines.append(line)

	text = "\n".join(out_lines)
	_write_if_changed(path, orig, text)


# ==============================================================================
# 4. HUD: PAUSED ELDER ROOT GUARD ALERT DIALOGUE + PULSING GUARD BANNER
# ==============================================================================
func _patch_hud_gd() -> void:
	var path := "res://UI/HUD.gd"
	var text := _read_norm(path)
	if text.is_empty():
		return
	var orig := text

	# 4a. Add state variables
	var hud_vars := """# --- Elder Root Guard Alert & Objective Banner UI ---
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

"""

	text = _replace_once(
		path, text,
		"# --- Boss HP Bar UI ---",
		hud_vars + "# --- Boss HP Bar UI ---",
		"var _elder_alert_overlay: Control",
		"HUD elder alert vars"
	)

	# 4b. Build banner & dialogue overlay in _ready()
	text = _replace_once(
		path, text,
		"\t_build_boss_bar()\n\t_build_death_screen()",
		"\t_build_guard_alert_banner()\n\t_build_boss_bar()\n\t_build_elder_alert_overlay()\n\t_build_death_screen()",
		"_build_elder_alert_overlay()",
		"build elder alert UI in _ready"
	)

	# 4c. Guarantee unpause if scene exits while alert is open
	text = _replace_once(
		path, text,
		"func _exit_tree() -> void:\n\tvar tree := get_tree()",
		"func _exit_tree() -> void:\n\tif _elder_alert_active:\n\t\t_elder_alert_active = false\n\t\tvar active_tree := get_tree()\n\t\tif active_tree != null:\n\t\t\tactive_tree.paused = false\n\tvar tree := get_tree()",
		"if _elder_alert_active:\n\t\t_elder_alert_active = false",
		"unpause safeguard in _exit_tree"
	)

	# 4d. Tick input-lock and dialogue blips while tree is paused
	text = _replace_once(
		path, text,
		"func _process(delta: float) -> void:\n\tif get_tree().paused or _victory_shown or _death_shown:\n\t\treturn",
		"func _process(delta: float) -> void:\n\tif _elder_alert_active:\n\t\t_elder_alert_input_lock = maxf(_elder_alert_input_lock - delta, 0.0)\n\t\tif _elder_alert_typing:\n\t\t\t_elder_alert_blip_timer -= delta\n\t\t\tif _elder_alert_blip_timer <= 0.0:\n\t\t\t\t_elder_alert_blip_timer = 0.065\n\t\t\t\tAudioManager.play_sfx(\"dialogue_blip\", -6.0, randf_range(0.95, 1.08), 0.03)\n\tif get_tree().paused or _victory_shown or _death_shown:\n\t\treturn",
		"if _elder_alert_active:\n\t\t_elder_alert_input_lock =",
		"elder alert tick in _process"
	)

	# 4e. Handle [E], [Space], [Enter], [Esc] and swallow gameplay keys during alert
	var alert_input := """func _unhandled_input(event: InputEvent) -> void:
\tif _elder_alert_active:
\t\tif event is InputEventKey and event.pressed and not event.echo:
\t\t\tvar code: int = event.physical_keycode
\t\t\tif _elder_alert_input_lock <= 0.0:
\t\t\t\tif code == KEY_E or code == KEY_SPACE or code == KEY_ENTER or code == KEY_KP_ENTER:
\t\t\t\t\t_advance_elder_alert()
\t\t\t\t\tget_viewport().set_input_as_handled()
\t\t\t\t\treturn
\t\t\t\telif code == KEY_ESCAPE:
\t\t\t\t\t_close_elder_alert()
\t\t\t\t\tget_viewport().set_input_as_handled()
\t\t\t\t\treturn
\t\t\tif code in [KEY_A, KEY_S, KEY_D, KEY_W, KEY_LEFT, KEY_RIGHT, KEY_UP, KEY_DOWN, KEY_J, KEY_K, KEY_L, KEY_SHIFT, KEY_E, KEY_SPACE, KEY_ENTER, KEY_KP_ENTER, KEY_ESCAPE]:
\t\t\t\tget_viewport().set_input_as_handled()
\t\treturn
\tif _victory_shown:
\t\treturn"""

	text = _replace_once(
		path, text,
		"func _unhandled_input(event: InputEvent) -> void:\n\tif _victory_shown:\n\t\treturn",
		alert_input,
		"if _elder_alert_active:\n\t\tif event is InputEventKey",
		"elder alert input handling"
	)

	# 4f. Block normal pause menu while Elder Root alert is open
	text = _replace_once(
		path, text,
		"\tif _victory_shown or _death_shown or _death_pending:\n\t\treturn\n\tvar paused: bool = not get_tree().paused",
		"\tif _victory_shown or _death_shown or _death_pending or _elder_alert_active:\n\t\treturn\n\tvar paused: bool = not get_tree().paused",
		"or _elder_alert_active:\n\t\treturn\n\tvar paused: bool",
		"block pause toggle during elder alert"
	)

	# 4g. Hide banner and force-close alert if Patch dies or wins
	text = _replace_once(
		path, text,
		"\t_death_pending = true\n\tif _pause_btn != null:\n\t\t_pause_btn.visible = false\n\t_clear_defeat_toast()",
		"\t_death_pending = true\n\tif _pause_btn != null:\n\t\t_pause_btn.visible = false\n\t_close_elder_alert(true)\n\thide_guard_objective()\n\t_clear_defeat_toast()",
		"_close_elder_alert(true)\n\thide_guard_objective()\n\t_clear_defeat_toast()",
		"clear elder alert on death pending"
	)

	text = _replace_once(
		path, text,
		"\thide_boss_bar()\n\tAudioManager.stop_bgm(0.45)",
		"\t_close_elder_alert(true)\n\thide_guard_objective()\n\thide_boss_bar()\n\tAudioManager.stop_bgm(0.45)",
		"_close_elder_alert(true)\n\thide_guard_objective()\n\thide_boss_bar()\n\tAudioManager.stop_bgm(0.45)",
		"clear elder alert on death screen"
	)

	text = _replace_once(
		path, text,
		"\thide_boss_bar()\n\n\tvar battle_secs: float =",
		"\t_close_elder_alert(true)\n\thide_guard_objective()\n\thide_boss_bar()\n\n\tvar battle_secs: float =",
		"_close_elder_alert(true)\n\thide_guard_objective()\n\thide_boss_bar()\n\n\tvar battle_secs: float =",
		"clear elder alert on victory screen"
	)

	# 4h. Add builders & runtime methods
	var hud_methods := """# ==============================================================================
# 4B. ELDER ROOT GUARD ALERT DIALOGUE & OBJECTIVE BANNER
# ==============================================================================
func _build_guard_alert_banner() -> void:
\t_guard_banner = PanelContainer.new()
\t_guard_banner.visible = false
\t_guard_banner.mouse_filter = Control.MOUSE_FILTER_IGNORE
\t_guard_banner.anchor_left = 0.5
\t_guard_banner.anchor_right = 0.5
\t_guard_banner.anchor_top = 0.0
\t_guard_banner.anchor_bottom = 0.0
\t_guard_banner.offset_left = -290.0
\t_guard_banner.offset_right = 290.0
\t_guard_banner.offset_top = 18.0
\t_guard_banner.offset_bottom = 90.0

\t_guard_banner_style = StyleBoxFlat.new()
\t_guard_banner_style.bg_color = Color("#181022", 0.95)
\t_guard_banner_style.border_color = Color("#FF3D6E")
\t_guard_banner_style.set_border_width_all(3)
\t_guard_banner_style.set_corner_radius_all(10)
\t_guard_banner_style.shadow_color = Color("#FF3D6E", 0.35)
\t_guard_banner_style.shadow_size = 14
\t_guard_banner_style.shadow_offset = Vector2.ZERO
\t_guard_banner_style.content_margin_left = 18
\t_guard_banner_style.content_margin_right = 18
\t_guard_banner_style.content_margin_top = 10
\t_guard_banner_style.content_margin_bottom = 10
\t_guard_banner.add_theme_stylebox_override("panel", _guard_banner_style)
\tadd_child(_guard_banner)

\tvar vbox := VBoxContainer.new()
\tvbox.alignment = BoxContainer.ALIGNMENT_CENTER
\tvbox.add_theme_constant_override("separation", 3)
\t_guard_banner.add_child(vbox)

\t_guard_banner_title = Label.new()
\t_guard_banner_title.text = "⚠ PATCH THE GUARDS TO SUMMON LORD GLITCH"
\t_guard_banner_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
\t_guard_banner_title.add_theme_color_override("font_color", Color("#FFE14D"))
\t_guard_banner_title.add_theme_font_size_override("font_size", 17)
\tvbox.add_child(_guard_banner_title)

\t_guard_banner_sub = Label.new()
\t_guard_banner_sub.text = "GUARDS REMAINING: --"
\t_guard_banner_sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
\t_guard_banner_sub.add_theme_color_override("font_color", Color("#F8FAFC"))
\t_guard_banner_sub.add_theme_font_size_override("font_size", 13)
\tvbox.add_child(_guard_banner_sub)


func show_guard_objective(remaining: int) -> void:
\tif _victory_shown or _death_shown or _death_pending or _guard_banner == null:
\t\treturn
\tif _guard_banner_fade_tween != null and _guard_banner_fade_tween.is_valid():
\t\t_guard_banner_fade_tween.kill()
\t_guard_banner_active = true
\t_guard_banner.visible = true
\t_guard_banner.modulate = Color.WHITE
\t_guard_banner_title.text = "⚠ PATCH THE GUARDS TO SUMMON LORD GLITCH"
\t_guard_banner_title.add_theme_color_override("font_color", Color("#FFE14D"))
\t_guard_banner_style.bg_color = Color("#181022", 0.95)
\t_guard_banner_style.border_color = Color("#FF3D6E")
\t_guard_banner_style.shadow_color = Color("#FF3D6E", 0.35)
\tupdate_guard_objective(remaining)

\tif _guard_banner_pulse_tween != null and _guard_banner_pulse_tween.is_valid():
\t\t_guard_banner_pulse_tween.kill()
\t_guard_banner_pulse_tween = create_tween().set_loops().set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
\t_guard_banner_pulse_tween.tween_property(_guard_banner_style, "border_color", Color("#FFE14D"), 0.45)
\t_guard_banner_pulse_tween.tween_property(_guard_banner_style, "border_color", Color("#FF3D6E"), 0.45)


func update_guard_objective(remaining: int) -> void:
\tif _guard_banner == null or not _guard_banner_active:
\t\treturn
\tvar count: int = maxi(remaining, 0)
\tvar noun: String = "GUARD" if count == 1 else "GUARDS"
\t_guard_banner_sub.text = "%d %s REMAINING  •  LORD GLITCH IS HIDDEN" % [count, noun]
\t_guard_banner.modulate = Color(1.45, 1.35, 1.0, 1.0)
\tvar flash_tw := create_tween().set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
\tflash_tw.tween_property(_guard_banner, "modulate", Color.WHITE, 0.22)


func complete_guard_objective() -> void:
\tif _guard_banner == null:
\t\treturn
\t_guard_banner_active = false
\tif _guard_banner_pulse_tween != null and _guard_banner_pulse_tween.is_valid():
\t\t_guard_banner_pulse_tween.kill()
\tif _guard_banner_fade_tween != null and _guard_banner_fade_tween.is_valid():
\t\t_guard_banner_fade_tween.kill()
\t_guard_banner.visible = true
\t_guard_banner.modulate = Color.WHITE
\t_guard_banner_title.text = "✓ ALL GUARDS PATCHED!"
\t_guard_banner_title.add_theme_color_override("font_color", Color("#7CF5FF"))
\t_guard_banner_sub.text = "LORD GLITCH IS REAPPEARING — GET READY!"
\t_guard_banner_style.bg_color = Color("#10202C", 0.96)
\t_guard_banner_style.border_color = Color("#7CF5FF")
\t_guard_banner_style.shadow_color = Color("#7CF5FF", 0.35)
\t_guard_banner_fade_tween = create_tween()
\t_guard_banner_fade_tween.tween_interval(2.0)
\t_guard_banner_fade_tween.tween_property(_guard_banner, "modulate:a", 0.0, 0.45)
\t_guard_banner_fade_tween.tween_callback(func() -> void:
\t\tif is_instance_valid(_guard_banner):
\t\t\t_guard_banner.visible = false
\t)


func hide_guard_objective() -> void:
\t_guard_banner_active = false
\tif _guard_banner_pulse_tween != null and _guard_banner_pulse_tween.is_valid():
\t\t_guard_banner_pulse_tween.kill()
\tif _guard_banner_fade_tween != null and _guard_banner_fade_tween.is_valid():
\t\t_guard_banner_fade_tween.kill()
\tif _guard_banner != null:
\t\t_guard_banner.visible = false


func _build_elder_alert_overlay() -> void:
\t_elder_alert_keycap_regex.compile("\\\\[[^\\\\[\\\\]]+\\\\]")

\t_elder_alert_overlay = Control.new()
\t_elder_alert_overlay.visible = false
\t_elder_alert_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
\t_elder_alert_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
\tadd_child(_elder_alert_overlay)

\t_elder_alert_dim = ColorRect.new()
\ttemp_dim_setup:
\t_elder_alert_dim.set_anchors_preset(Control.PRESET_FULL_RECT)
\t_elder_alert_dim.color = Color("#060912", 0.76)
\t_elder_alert_dim.mouse_filter = Control.MOUSE_FILTER_STOP
\t_elder_alert_overlay.add_child(_elder_alert_dim)

\tvar center := CenterContainer.new()
\tcenter.set_anchors_preset(Control.PRESET_FULL_RECT)
\tcenter.mouse_filter = Control.MOUSE_FILTER_IGNORE
\t_elder_alert_overlay.add_child(center)

\t_elder_alert_card = PanelContainer.new()
\t_elder_alert_card.custom_minimum_size = Vector2(880, 0)
\t_elder_alert_card_style = StyleBoxFlat.new()
\t_elder_alert_card_style.bg_color = Color("#111726", 0.98)
\t_elder_alert_card_style.border_color = Color("#FFC93C")
\t_elder_alert_card_style.set_border_width_all(4)
\t_elder_alert_card_style.set_corner_radius_all(14)
\t_elder_alert_card_style.shadow_color = Color("#FF3D6E", 0.40)
\t_elder_alert_card_style.shadow_size = 24
\t_elder_alert_card_style.shadow_offset = Vector2.ZERO
\t_elder_alert_card_style.content_margin_left = 22
\t_elder_alert_card_style.content_margin_right = 24
\t_elder_alert_card_style.content_margin_top = 18
\t_elder_alert_card_style.content_margin_bottom = 18
\t_elder_alert_card.add_theme_stylebox_override("panel", _elder_alert_card_style)
\tcenter.add_child(_elder_alert_card)

\tvar outer_hbox := HBoxContainer.new()
\touter_hbox.add_theme_constant_override("separation", 20)
\t_elder_alert_card.add_child(outer_hbox)

\tvar portrait_box := PanelContainer.new()
\tportrait_box.custom_minimum_size = Vector2(132, 132)
\tportrait_box.size_flags_vertical = Control.SIZE_SHRINK_CENTER
\tvar port_style := StyleBoxFlat.new()
\tport_style.bg_color = Color("#1A2438")
\tport_style.border_color = Color("#7CF5FF")
\tport_style.set_border_width_all(2)
\tport_style.set_corner_radius_all(10)
\tport_style.set_content_margin_all(6)
\tportrait_box.add_theme_stylebox_override("panel", port_style)
\touter_hbox.add_child(portrait_box)

\tif ResourceLoader.exists(ELDER_ALERT_PORTRAIT_PATH):
\t\tvar tr := TextureRect.new()
\t\ttr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
\t\ttr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
\t\tvar atlas := AtlasTexture.new()
\t\tatlas.atlas = load(ELDER_ALERT_PORTRAIT_PATH) as Texture2D
\t\tatlas.region = Rect2(0, 0, 512, 512)
\t\ttr.texture = atlas
\t\tportrait_box.add_child(tr)

\tvar right_vbox := VBoxContainer.new()
\tright_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
\tright_vbox.add_theme_constant_override("separation", 12)
\touter_hbox.add_child(right_vbox)

\tvar header := HBoxContainer.new()
\theader.add_theme_constant_override("separation", 10)
\tright_vbox.add_child(header)

\tvar name_lbl := Label.new()
\tname_lbl.text = "ELDER ROOT"
\tname_lbl.add_theme_font_size_override("font_size", 22)
\tname_lbl.add_theme_color_override("font_color", Color("#7CF5FF"))
\theader.add_child(name_lbl)

\tvar badge_pill := PanelContainer.new()
\tvar bp_style := StyleBoxFlat.new()
\tbp_style.bg_color = Color("#341020")
\tbp_style.border_color = Color("#FF3D6E")
\tbp_style.set_border_width_all(2)
\tbp_style.set_corner_radius_all(6)
\tbp_style.content_margin_left = 10
\tbp_style.content_margin_right = 10
\tbp_style.content_margin_top = 3
\tbp_style.content_margin_bottom = 3
\tbadge_pill.add_theme_stylebox_override("panel", bp_style)
\theader.add_child(badge_pill)

\tvar badge_lbl := Label.new()
\tbadge_lbl.text = "⚠ URGENT // GAME PAUSED"
\tbadge_lbl.add_theme_font_size_override("font_size", 13)
\tbadge_lbl.add_theme_color_override("font_color", Color("#FFE14D"))
\tbadge_pill.add_child(badge_lbl)

\tvar header_spacer := Control.new()
\theader_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
\theader.add_child(header_spacer)

\t_elder_alert_counter = Label.new()
\t_elder_alert_counter.add_theme_font_size_override("font_size", 14)
\t_elder_alert_counter.add_theme_color_override("font_color", Color("#9CB3C9"))
\theader.add_child(_elder_alert_counter)

\tvar div := ColorRect.new()
\tdiv.custom_minimum_size = Vector2(0, 2)
\tdiv.color = Color("#FFC93C", 0.55)
\tright_vbox.add_child(div)

\t_elder_alert_text = RichTextLabel.new()
\t_elder_alert_text.bbcode_enabled = false
\t_elder_alert_text.fit_content = true
\t_elder_alert_text.scroll_active = false
\t_elder_alert_text.custom_minimum_size = Vector2(0, 74)
\t_elder_alert_text.add_theme_font_size_override("normal_font_size", 21)
\t_elder_alert_text.add_theme_font_size_override("bold_font_size", 21)
\t_elder_alert_text.add_theme_color_override("default_color", Color("#F8FAFC"))
\tright_vbox.add_child(_elder_alert_text)

\tvar footer := HBoxContainer.new()
\tfooter.alignment = BoxContainer.ALIGNMENT_CENTER
\tright_vbox.add_child(footer)

\t_elder_alert_dots = HBoxContainer.new()
\t_elder_alert_dots.add_theme_constant_override("separation", 6)
\tfooter.add_child(_elder_alert_dots)

\tvar footer_spacer := Control.new()
\tfooter_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
\tfooter.add_child(footer_spacer)

\tvar esc_hint := Label.new()
\tesc_hint.text = "[Esc] Close   "
\tesc_hint.add_theme_font_size_override("font_size", 13)
\tesc_hint.add_theme_color_override("font_color", Color("#94A3B8"))
\tfooter.add_child(esc_hint)

\t_elder_alert_btn = Button.new()
\t_elder_alert_btn.focus_mode = Control.FOCUS_NONE
\t_elder_alert_btn.add_theme_font_size_override("font_size", 15)
\t_elder_alert_btn.add_theme_color_override("font_color", Color("#111726"))
\t_elder_alert_btn.add_theme_color_override("font_hover_color", Color("#111726"))
\t_elder_alert_btn.add_theme_color_override("font_pressed_color", Color("#111726"))
\tvar btn_sb := StyleBoxFlat.new()
\tbtn_sb.bg_color = Color("#FFC93C")
\tbtn_sb.set_corner_radius_all(6)
\tbtn_sb.content_margin_left = 14
\tbtn_sb.content_margin_right = 14
\tbtn_sb.content_margin_top = 6
\tbtn_sb.content_margin_bottom = 6
\t_elder_alert_btn.add_theme_stylebox_override("normal", btn_sb)
\tvar btn_hover := btn_sb.duplicate() as StyleBoxFlat
\tbtn_hover.bg_color = Color("#FFE14D")
\t_elder_alert_btn.add_theme_stylebox_override("hover", btn_hover)
\t_elder_alert_btn.add_theme_stylebox_override("pressed", btn_hover)
\t_elder_alert_btn.pressed.connect(func() -> void:
\t\tif _elder_alert_input_lock <= 0.0:
\t\t\t_advance_elder_alert()
\t)
\tfooter.add_child(_elder_alert_btn)


func show_elder_guard_alert(remaining_guards: int) -> void:
\tif _victory_shown or _death_shown or _death_pending or _elder_alert_active:
\t\treturn
\tif _elder_alert_overlay == null:
\t\treturn
\tvar count: int = maxi(remaining_guards, 1)
\tvar guard_word: String = "guard" if count == 1 else "guards"
\t_elder_alert_lines = [
\t\t"Hold on, Patch! Lord Glitch vanished behind his shield and summoned reinforcements—%d %s stand in the Citadel!" % [count, guard_word],
\t\t"Patch and defeat ALL %d %s with [J], [K], or [L] to shatter the barrier and force Lord Glitch to reappear!" % [count, guard_word],
\t]
\t_elder_alert_idx = 0
\t_elder_alert_active = true
\t_elder_alert_input_lock = 0.30
\t_elder_alert_prev_paused = get_tree().paused
\tget_tree().paused = true
\t_overlay_box.visible = false
\tAudioManager.set_bgm_volume(-8.0, 0.18)

\t_elder_alert_overlay.visible = true
\t_elder_alert_dim.modulate.a = 0.0
\t_elder_alert_card.modulate.a = 0.0
\tvar intro := create_tween().set_pause_mode(Tween.TWEEN_PAUSE_PROCESS).set_parallel(true)
\tintro.tween_property(_elder_alert_dim, "modulate:a", 1.0, 0.18)
\tintro.tween_property(_elder_alert_card, "modulate:a", 1.0, 0.20)

\tif _elder_alert_pulse_tween != null and _elder_alert_pulse_tween.is_valid():
\t\t_elder_alert_pulse_tween.kill()
\t_elder_alert_pulse_tween = create_tween().set_loops().set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
\t_elder_alert_pulse_tween.tween_property(_elder_alert_card_style, "border_color", Color("#FF3D6E"), 0.50)
\t_elder_alert_pulse_tween.tween_property(_elder_alert_card_style, "border_color", Color("#FFC93C"), 0.50)

\t_show_elder_alert_line()


func _advance_elder_alert() -> void:
\tif not _elder_alert_active:
\t\treturn
\tif _elder_alert_typing:
\t\tif _elder_alert_type_tween != null and _elder_alert_type_tween.is_valid():
\t\t\t_elder_alert_type_tween.kill()
\t\t_elder_alert_text.visible_ratio = 1.0
\t\t_elder_alert_typing = false
\t\t_elder_alert_btn.modulate.a = 1.0
\t\treturn
\t_elder_alert_idx += 1
\tif _elder_alert_idx >= _elder_alert_lines.size():
\t\t_close_elder_alert()
\telse:
\t\t_show_elder_alert_line()


func _show_elder_alert_line() -> void:
\tAudioManager.play_sfx("dialogue_blip", -2.0, 1.0, 0.05)
\t_elder_alert_counter.text = "%d / %d" % [_elder_alert_idx + 1, _elder_alert_lines.size()]
\tfor c in _elder_alert_dots.get_children():
\t\tc.queue_free()
\tfor i in _elder_alert_lines.size():
\t\tvar dot := ColorRect.new()
\t\tdot.custom_minimum_size = Vector2(22 if i == _elder_alert_idx else 8, 6)
\t\tdot.color = Color("#FFC93C") if i == _elder_alert_idx else Color("#3B4C66")
\t\t_elder_alert_dots.add_child(dot)

\tvar is_last: bool = _elder_alert_idx == _elder_alert_lines.size() - 1
\t_elder_alert_btn.text = "[E] / [SPACE] RESUME FIGHT" if is_last else "[E] / [SPACE] NEXT  ▸"

\tvar line: String = _elder_alert_lines[_elder_alert_idx]
\t_set_elder_alert_text(line)
\t_elder_alert_text.visible_ratio = 0.0

\tif _elder_alert_type_tween != null and _elder_alert_type_tween.is_valid():
\t\t_elder_alert_type_tween.kill()
\t_elder_alert_typing = true
\t_elder_alert_blip_timer = 0.0
\t_elder_alert_btn.modulate.a = 0.55

\tvar duration: float = clampf(float(maxi(line.length(), 1)) / 52.0, 0.30, 1.80)
\t_elder_alert_type_tween = create_tween().set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
\t_elder_alert_type_tween.tween_property(_elder_alert_text, "visible_ratio", 1.0, duration)
\t_elder_alert_type_tween.tween_callback(func() -> void:
\t\t_elder_alert_typing = false
\t\t_elder_alert_btn.modulate.a = 1.0
\t)


func _set_elder_alert_text(raw: String) -> void:
\t_elder_alert_text.clear()
\tvar cursor: int = 0
\tfor m in _elder_alert_keycap_regex.search_all(raw):
\t\tvar start: int = m.get_start()
\t\tvar token: String = m.get_string()
\t\tif start > cursor:
\t\t\t_elder_alert_text.add_text(raw.substr(cursor, start - cursor))
\t\tif token.to_upper() in ELDER_ALERT_KEYCAPS:
\t\t\t_elder_alert_text.push_bold()
\t\t\t_elder_alert_text.push_color(Color("#FFC93C"))
\t\t\t_elder_alert_text.add_text(token)
\t\t\t_elder_alert_text.pop()
\t\t\t_elder_alert_text.pop()
\t\telse:
\t\t\t_elder_alert_text.add_text(token)
\t\tcursor = m.get_end()
\tif cursor < raw.length():
\t\t_elder_alert_text.add_text(raw.substr(cursor))


func _close_elder_alert(force_silent: bool = false) -> void:
\tif not _elder_alert_active:
\t\treturn
\tif _elder_alert_type_tween != null and _elder_alert_type_tween.is_valid():
\t\t_elder_alert_type_tween.kill()
\tif _elder_alert_pulse_tween != null and _elder_alert_pulse_tween.is_valid():
\t\t_elder_alert_pulse_tween.kill()
\t_elder_alert_typing = false
\t_elder_alert_active = false
\t_elder_alert_idx = 0
\tif _elder_alert_overlay != null:
\t\t_elder_alert_overlay.visible = false
\tif not force_silent:
\t\tAudioManager.play_sfx("ui_click", -3.0, 1.0, 0.03)
\t\tAudioManager.set_bgm_volume(0.0, 0.25)
\tif not _victory_shown and not _death_shown:
\t\tvar tree := get_tree()
\t\tif tree != null:
\t\t\ttree.paused = _elder_alert_prev_paused


"""

	text = _replace_once(
		path, text,
		"# ==============================================================================\n# 5. SIGNAL HANDLERS, ENEMY HOOKS & NAVIGATION\n# ==============================================================================",
		hud_methods + "# ==============================================================================\n# 5. SIGNAL HANDLERS, ENEMY HOOKS & NAVIGATION\n# ==============================================================================",
		"func show_elder_guard_alert(",
		"elder alert HUD builders & handlers"
	)

	_write_if_changed(path, orig, text)


# ==============================================================================
# HELPERS
# ==============================================================================
func _replace_once(
	path: String,
	text: String,
	old_str: String,
	new_str: String,
	already_marker: String,
	label: String
) -> String:
	if not already_marker.is_empty() and text.contains(already_marker):
		return text
	var idx: int = text.find(old_str)
	if idx == -1:
		push_warning("%s: Could not find patch anchor for '%s'." % [path, label])
		return text
	return text.substr(0, idx) + new_str + text.substr(idx + old_str.length())


func _read_norm(res_path: String) -> String:
	if not FileAccess.file_exists(res_path):
		_missing_files.append(res_path)
		return ""
	var f := FileAccess.open(res_path, FileAccess.READ)
	if f == null:
		push_error("Failed to read %s (err %d)" % [res_path, FileAccess.get_open_error()])
		return ""
	var s: String = f.get_as_text()
	f.close()
	return s.replace("\r\n", "\n").replace("\r", "\n")


func _write_if_changed(res_path: String, orig: String, updated: String) -> void:
	if updated == orig:
		_unchanged_files.append(res_path)
		return

	_backup_file(res_path, orig)

	var f := FileAccess.open(res_path, FileAccess.WRITE)
	if f == null:
		push_error("Failed to write %s (err %d)" % [res_path, FileAccess.get_open_error()])
		return
	f.store_string(updated)
	f.close()
	_updated_files.append(res_path)


func _backup_file(res_path: String, orig_content: String) -> void:
	var rel: String = res_path.trim_prefix("res://")
	var backup_path: String = BACKUP_ROOT + rel
	if FileAccess.file_exists(backup_path):
		return
	var abs_dir: String = ProjectSettings.globalize_path(backup_path.get_base_dir())
	DirAccess.make_dir_recursive_absolute(abs_dir)
	var bf := FileAccess.open(backup_path, FileAccess.WRITE)
	if bf != null:
		bf.store_string(orig_content)
		bf.close()
