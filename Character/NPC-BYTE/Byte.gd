extends Node2D

# ==============================================================================
# 1. TUNABLE SHOP PRICES & UPGRADE VALUES (Fallback when GameState is absent)
# ==============================================================================
@export_group("Shop Prices (Bits)")
@export var hp_upgrade_cost: int = 2
@export var slash_upgrade_cost: int = 3
@export var cooldown_upgrade_cost: int = 3

@export_group("Upgrade Amounts")
@export var hp_bonus: int = 1
@export var slash_damage_bonus: int = 1
@export var cooldown_multiplier: float = 0.80

@export_group("Optional Icons")
@export var icons_texture: Texture2D

# ==============================================================================
# 2. NODE REFERENCES & LIVE STATE
# ==============================================================================
@onready var sprite: AnimatedSprite2D = $AnimatedSprite2D
@onready var interact_zone: Area2D = $InteractZone

var _patch: CharacterBody2D = null
var _player_in_range: bool = false
var _shop_open: bool = false

var _prompt_label: Label
var _shop_layer: CanvasLayer
var _center_box: CenterContainer
var _bits_pill_label: Label
var _status_label: Label

var _rows: Dictionary = {}


# ==============================================================================
# 3. BUILT-IN GODOT LOOP
# ==============================================================================
func _ready() -> void:
	if icons_texture == null and ResourceLoader.exists("res://Assets/Upgrade_Icons.png"):
		icons_texture = load("res://Assets/Upgrade_Icons.png")

	sprite.play(&"Idle")
	_build_prompt()
	_build_shop_ui()
	interact_zone.body_entered.connect(_on_body_entered)
	interact_zone.body_exited.connect(_on_body_exited)


func _exit_tree() -> void:
	if _shop_open and _patch != null and is_instance_valid(_patch) and _patch.has_method("set_controls_locked"):
		_patch.set_controls_locked(false)


func _input(event: InputEvent) -> void:
	if not _player_in_range or _patch == null or not is_instance_valid(_patch):
		return

	if event is InputEventKey and event.pressed and not event.echo:
		match event.physical_keycode:
			KEY_E:
				_toggle_shop()
				get_viewport().set_input_as_handled()
			KEY_1:
				if _shop_open:
					_buy_upgrade("hp")
					get_viewport().set_input_as_handled()
			KEY_2:
				if _shop_open:
					_buy_upgrade("slash")
					get_viewport().set_input_as_handled()
			KEY_3:
				if _shop_open:
					_buy_upgrade("cd")
					get_viewport().set_input_as_handled()
			KEY_ESCAPE:
				if _shop_open:
					_set_shop_open(false)
					get_viewport().set_input_as_handled()
			KEY_A, KEY_S, KEY_D, KEY_W, KEY_LEFT, KEY_RIGHT, KEY_UP, KEY_DOWN, KEY_J, KEY_K, KEY_L, KEY_SHIFT, KEY_SPACE:
				if _shop_open:
					get_viewport().set_input_as_handled()


# ==============================================================================
# 4. SHOP LOGIC & STAT UPGRADES
# ==============================================================================
func _set_shop_open(open: bool) -> void:
	_shop_open = open
	_center_box.visible = _shop_open
	_prompt_label.visible = _player_in_range and not _shop_open
	if _patch != null and is_instance_valid(_patch) and _patch.has_method("set_controls_locked"):
		_patch.set_controls_locked(_shop_open)
	if _shop_open:
		_set_status("Spend Bits to upgrade Patch! [Keys 1–3 or Click]", Color("#FFC93C"))
		_refresh_buttons()


func _toggle_shop() -> void:
	_set_shop_open(not _shop_open)


func _set_status(msg: String, tint: Color) -> void:
	_status_label.text = msg
	_status_label.modulate = tint


func _buy_upgrade(id: String) -> void:
	if _patch == null or not is_instance_valid(_patch):
		return

	var gs := get_node_or_null("/root/GameState")
	var row: Dictionary = _rows[id]

	match id:
		"hp":
			var lv: int = int(gs.hp_upgrade_level) if gs != null else 0
			var cap: int = int(gs.HP_MAX_LEVEL) if gs != null else 6
			var cost: int = gs.get_hp_upgrade_cost() if gs != null else hp_upgrade_cost
			if lv >= cap:
				_deny(row, "Firewall Shell is already MAXED.")
				return
			if _patch.coins < cost:
				_deny(row, "Need %d Bits for Firewall Shell." % cost)
				return
			if gs != null:
				gs.purchase_hp_upgrade(_patch)
			else:
				_patch.add_coins(-cost)
				_patch.max_hp += hp_bonus
				_patch.heal(_patch.max_hp)
				hp_upgrade_cost += 1
			_confirm(row, "Firewall Shell upgraded! Max HP: %d (Full Heal)" % _patch.max_hp)

		"slash":
			var lv: int = int(gs.slash_upgrade_level) if gs != null else 0
			var cap: int = int(gs.SLASH_MAX_LEVEL) if gs != null else 6
			var cost: int = gs.get_slash_upgrade_cost() if gs != null else slash_upgrade_cost
			if lv >= cap:
				_deny(row, "Patch Blade is already MAXED.")
				return
			if _patch.coins < cost:
				_deny(row, "Need %d Bits for Patch Blade." % cost)
				return
			if gs != null:
				gs.purchase_slash_upgrade(_patch)
			else:
				_patch.add_coins(-cost)
				_patch.slash_min_damage += slash_damage_bonus
				_patch.slash_max_damage += slash_damage_bonus
				slash_upgrade_cost += 2
			_confirm(row, "Patch Blade upgraded! Slash: %d–%d DMG" % [_patch.slash_min_damage, _patch.slash_max_damage])

		"cd":
			var lv: int = int(gs.cooldown_upgrade_level) if gs != null else 0
			var cap: int = int(gs.COOLDOWN_MAX_LEVEL) if gs != null else 5
			var cost: int = gs.get_cooldown_upgrade_cost() if gs != null else cooldown_upgrade_cost
			if lv >= cap:
				_deny(row, "Turbo Clock is already MAXED.")
				return
			if _patch.coins < cost:
				_deny(row, "Need %d Bits for Turbo Clock." % cost)
				return
			if gs != null:
				gs.purchase_cooldown_upgrade(_patch)
			else:
				_patch.add_coins(-cost)
				_patch.dash_cooldown = max(_patch.dash_cooldown * cooldown_multiplier, 0.12)
				_patch.slash_cooldown = max(_patch.slash_cooldown * cooldown_multiplier, 0.10)
				_patch.bolt_cooldown = max(_patch.bolt_cooldown * cooldown_multiplier, 0.45)
				_patch.nova_cooldown = max(_patch.nova_cooldown * cooldown_multiplier, 2.50)
				cooldown_upgrade_cost += 2
			_confirm(row, "Turbo Clock upgraded! Cooldowns reduced by 20%%.")

	_refresh_buttons()


func _confirm(row: Dictionary, msg: String) -> void:
	AudioManager.play_sfx("shop_buy", -1.0, 1.0, 0.03)
	_set_status(msg, Color("#4ADE80"))
	var btn := row["button"] as Button
	btn.pivot_offset = btn.size * 0.5
	var tw := create_tween()
	tw.tween_property(btn, "scale", Vector2(1.025, 1.04), 0.07)
	tw.tween_property(btn, "scale", Vector2.ONE, 0.11)


func _deny(row: Dictionary, msg: String) -> void:
	AudioManager.play_sfx("shop_deny", -1.5, 1.0, 0.03)
	_set_status(msg, Color("#FF5D5D"))
	var btn := row["button"] as Button
	var base_x: float = btn.position.x
	var tw := create_tween()
	tw.tween_property(btn, "position:x", base_x + 5.0, 0.04)
	tw.tween_property(btn, "position:x", base_x - 5.0, 0.04)
	tw.tween_property(btn, "position:x", base_x, 0.04)


func _refresh_buttons() -> void:
	var has_patch: bool = _patch != null and is_instance_valid(_patch)
	var bits: int = _patch.coins if has_patch else 0
	var gs := get_node_or_null("/root/GameState")
	_bits_pill_label.text = "BITS: %d" % bits

	# [1] Firewall Shell
	var hp_lv: int = int(gs.hp_upgrade_level) if gs != null else 0
	var hp_cap: int = int(gs.HP_MAX_LEVEL) if gs != null else 6
	var hp_cost: int = gs.get_hp_upgrade_cost() if gs != null else hp_upgrade_cost
	var cur_max_hp: int = int(_patch.max_hp) if has_patch else 3
	_update_row(
		"hp", "[1] FIREWALL SHELL",
		"Max HP %d → %d + Full Heal" % [cur_max_hp, cur_max_hp + 1] if hp_lv < hp_cap else "Max HP %d (Capped)" % cur_max_hp,
		hp_lv, hp_cap, hp_cost, bits, hp_lv >= hp_cap, Color("#7CF5FF")
	)

	# [2] Patch Blade
	var sl_lv: int = int(gs.slash_upgrade_level) if gs != null else 0
	var sl_cap: int = int(gs.SLASH_MAX_LEVEL) if gs != null else 6
	var sl_cost: int = gs.get_slash_upgrade_cost() if gs != null else slash_upgrade_cost
	var s_min: int = int(_patch.slash_min_damage) if has_patch else 1
	var s_max: int = int(_patch.slash_max_damage) if has_patch else 3
	_update_row(
		"slash", "[2] PATCH BLADE",
		"Slash %d–%d → %d–%d (+Bolt/Nova DMG)" % [s_min, s_max, s_min + 1, s_max + 1] if sl_lv < sl_cap else "Slash %d–%d DMG (Capped)" % [s_min, s_max],
		sl_lv, sl_cap, sl_cost, bits, sl_lv >= sl_cap, Color("#FFC93C")
	)

	# [3] Turbo Clock
	var cd_lv: int = int(gs.cooldown_upgrade_level) if gs != null else 0
	var cd_cap: int = int(gs.COOLDOWN_MAX_LEVEL) if gs != null else 5
	var cd_cost: int = gs.get_cooldown_upgrade_cost() if gs != null else cooldown_upgrade_cost
	var b_cd: float = float(_patch.bolt_cooldown) if has_patch else 1.85
	var n_cd: float = float(_patch.nova_cooldown) if has_patch else 9.00
	_update_row(
		"cd", "[3] TURBO CLOCK",
		"-20%% CDs | Bolt %.2fs / Nova %.1fs" % [b_cd, n_cd] if cd_lv < cd_cap else "Max Speed | Bolt %.2fs / Nova %.1fs" % [b_cd, n_cd],
		cd_lv, cd_cap, cd_cost, bits, cd_lv >= cd_cap, Color("#2EC4B6")
	)


func _update_row(
	id: String, title_text: String, sub_text: String,
	lv: int, cap: int, cost: int, bits: int, locked_out: bool,
	accent: Color
) -> void:
	var row: Dictionary = _rows[id]
	var btn := row["button"] as Button
	var title_lbl := row["title"] as Label
	var sub_lbl := row["sub"] as Label
	var pip_row := row["pips"] as HBoxContainer
	var cost_lbl := row["cost"] as Label

	title_lbl.text = title_text
	title_lbl.modulate = Color("#94A3B8") if locked_out else accent
	sub_lbl.text = sub_text
	cost_lbl.text = "MAXED" if locked_out else "%d BITS" % cost
	cost_lbl.modulate = Color("#64748B") if locked_out else (Color("#FFC93C") if bits >= cost else Color("#FF5D5D"))
	btn.disabled = locked_out or bits < cost

	for child in pip_row.get_children():
		pip_row.remove_child(child)
		child.queue_free()
	if lv >= 0 and cap > 0:
		for i in cap:
			var pip := ColorRect.new()
			pip.custom_minimum_size = Vector2(14, 5)
			pip.color = accent if i < lv else Color("#334155")
			pip.mouse_filter = Control.MOUSE_FILTER_IGNORE
			pip_row.add_child(pip)


func _on_body_entered(body: Node2D) -> void:
	if body.name == "Patch" or body.is_in_group("player"):
		_patch = body as CharacterBody2D
		_player_in_range = true
		if not _shop_open:
			_prompt_label.visible = true


func _on_body_exited(body: Node2D) -> void:
	if body.name == "Patch" or body.is_in_group("player"):
		_player_in_range = false
		_prompt_label.visible = false
		if _shop_open:
			_set_shop_open(false)


# ==============================================================================
# 5. UPGRADED TERMINAL UI BUILDER (Fits comfortably inside 1152x648)
# ==============================================================================
func _build_prompt() -> void:
	_prompt_label = Label.new()
	_prompt_label.text = "[E] Byte's Shop"
	_prompt_label.position = Vector2(-46.0, -90.0)
	_prompt_label.scale = Vector2.ONE / scale
	_prompt_label.modulate = Color("#FFC93C")
	_prompt_label.visible = false
	add_child(_prompt_label)


func _build_shop_ui() -> void:
	_shop_layer = CanvasLayer.new()
	_shop_layer.layer = 11
	add_child(_shop_layer)

	_center_box = CenterContainer.new()
	_center_box.visible = false
	_center_box.set_anchors_preset(Control.PRESET_FULL_RECT)
	_shop_layer.add_child(_center_box)

	var shop_panel := PanelContainer.new()
	shop_panel.custom_minimum_size = Vector2(640, 0)

	var style := StyleBoxFlat.new()
	style.bg_color = Color("#141824", 0.97)
	style.border_color = Color("#2EC4B6")
	style.set_border_width_all(3)
	style.set_corner_radius_all(10)
	style.content_margin_left = 20
	style.content_margin_right = 20
	style.content_margin_top = 16
	style.content_margin_bottom = 16
	shop_panel.add_theme_stylebox_override("panel", style)
	_center_box.add_child(shop_panel)

	var main_vbox := VBoxContainer.new()
	main_vbox.add_theme_constant_override("separation", 10)
	shop_panel.add_child(main_vbox)

	var header_hbox := HBoxContainer.new()
	header_hbox.add_theme_constant_override("separation", 12)
	main_vbox.add_child(header_hbox)

	var title := Label.new()
	title.text = "BYTE'S UPGRADE TERMINAL"
	title.modulate = Color("#2EC4B6")
	title.add_theme_font_size_override("font_size", 18)
	header_hbox.add_child(title)

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header_hbox.add_child(spacer)

	var bits_pill := PanelContainer.new()
	var pill_style := StyleBoxFlat.new()
	pill_style.bg_color = Color("#232836")
	pill_style.border_color = Color("#FFC93C")
	pill_style.set_border_width_all(1)
	pill_style.set_corner_radius_all(5)
	pill_style.content_margin_left = 10
	pill_style.content_margin_right = 10
	pill_style.content_margin_top = 3
	pill_style.content_margin_bottom = 3
	bits_pill.add_theme_stylebox_override("panel", pill_style)
	header_hbox.add_child(bits_pill)

	_bits_pill_label = Label.new()
	_bits_pill_label.text = "BITS: 0"
	_bits_pill_label.modulate = Color("#FFC93C")
	_bits_pill_label.add_theme_font_size_override("font_size", 14)
	bits_pill.add_child(_bits_pill_label)

	var close_hint := Label.new()
	close_hint.text = "[E / Esc]"
	close_hint.modulate = Color("#7CF5FF")
	header_hbox.add_child(close_hint)

	_status_label = Label.new()
	_status_label.text = "Spend Bits to upgrade Patch!"
	_status_label.modulate = Color("#FFC93C")
	_status_label.add_theme_font_size_override("font_size", 13)
	main_vbox.add_child(_status_label)

	var items_vbox := VBoxContainer.new()
	items_vbox.add_theme_constant_override("separation", 7)
	main_vbox.add_child(items_vbox)

	_rows["hp"] = _create_shop_row(items_vbox, Rect2(40, 350, 290, 290), Color("#7CF5FF"), "♥", func() -> void: _buy_upgrade("hp"))
	_rows["slash"] = _create_shop_row(items_vbox, Rect2(365, 350, 290, 290), Color("#FFC93C"), "⚔", func() -> void: _buy_upgrade("slash"))
	_rows["cd"] = _create_shop_row(items_vbox, Rect2(685, 350, 290, 290), Color("#2EC4B6"), "⏱", func() -> void: _buy_upgrade("cd"))


func _create_shop_row(
	parent: Node, icon_rect: Rect2, accent: Color, glyph: String, on_click: Callable
) -> Dictionary:
	var btn := Button.new()
	btn.custom_minimum_size = Vector2(0, 62)
	btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	btn.pressed.connect(on_click)
	btn.mouse_entered.connect(func() -> void: AudioManager.play_sfx("ui_hover", -5.0, 1.0, 0.03))

	var btn_style := StyleBoxFlat.new()
	btn_style.bg_color = Color("#1F2433")
	btn_style.border_color = Color(accent.r, accent.g, accent.b, 0.45)
	btn_style.set_border_width_all(2)
	btn_style.set_corner_radius_all(6)
	btn.add_theme_stylebox_override("normal", btn_style)

	var hover_style := btn_style.duplicate()
	hover_style.bg_color = Color("#293044")
	hover_style.border_color = Color("#FFC93C")
	btn.add_theme_stylebox_override("hover", hover_style)

	var disabled_style := btn_style.duplicate()
	disabled_style.bg_color = Color("#171A24")
	disabled_style.border_color = Color("#303646")
	btn.add_theme_stylebox_override("disabled", disabled_style)

	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.add_theme_constant_override("margin_left", 10)
	margin.add_theme_constant_override("margin_right", 14)
	margin.add_theme_constant_override("margin_top", 6)
	margin.add_theme_constant_override("margin_bottom", 6)
	btn.add_child(margin)

	var hbox := HBoxContainer.new()
	hbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hbox.add_theme_constant_override("separation", 12)
	margin.add_child(hbox)

	if icons_texture != null and icon_rect.size != Vector2.ZERO:
		var tex_rect := TextureRect.new()
		tex_rect.custom_minimum_size = Vector2(46, 46)
		tex_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tex_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		tex_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var atlas := AtlasTexture.new()
		atlas.atlas = icons_texture
		atlas.region = icon_rect
		tex_rect.texture = atlas
		hbox.add_child(tex_rect)
	else:
		var badge := PanelContainer.new()
		badge.custom_minimum_size = Vector2(46, 46)
		badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var badge_style := StyleBoxFlat.new()
		badge_style.bg_color = Color(accent.r, accent.g, accent.b, 0.16)
		badge_style.border_color = accent
		badge_style.set_border_width_all(2)
		badge_style.set_corner_radius_all(6)
		badge.add_theme_stylebox_override("panel", badge_style)
		var g_lbl := Label.new()
		g_lbl.text = glyph
		g_lbl.modulate = accent
		g_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		g_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		g_lbl.add_theme_font_size_override("font_size", 24)
		g_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		badge.add_child(g_lbl)
		hbox.add_child(badge)

	var info_vbox := VBoxContainer.new()
	info_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	info_vbox.alignment = BoxContainer.ALIGNMENT_CENTER
	info_vbox.add_theme_constant_override("separation", 2)
	info_vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hbox.add_child(info_vbox)

	var top_line := HBoxContainer.new()
	top_line.add_theme_constant_override("separation", 10)
	top_line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	info_vbox.add_child(top_line)

	var title_lbl := Label.new()
	title_lbl.add_theme_font_size_override("font_size", 14)
	title_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top_line.add_child(title_lbl)

	var pip_row := HBoxContainer.new()
	pip_row.alignment = BoxContainer.ALIGNMENT_CENTER
	pip_row.add_theme_constant_override("separation", 3)
	pip_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top_line.add_child(pip_row)

	var sub_lbl := Label.new()
	sub_lbl.modulate = Color("#CBD5E1")
	sub_lbl.add_theme_font_size_override("font_size", 12)
	sub_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	info_vbox.add_child(sub_lbl)

	var cost_lbl := Label.new()
	cost_lbl.custom_minimum_size = Vector2(78, 0)
	cost_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	cost_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	cost_lbl.add_theme_font_size_override("font_size", 14)
	cost_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hbox.add_child(cost_lbl)

	parent.add_child(btn)
	return {
		"button": btn,
		"title": title_lbl,
		"sub": sub_lbl,
		"pips": pip_row,
		"cost": cost_lbl,
	}
