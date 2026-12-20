extends Node2D

# ==============================================================================
# 1. TUNABLE SHOP PRICES & UPGRADE VALUES (Edit in Godot's Inspector panel)
# ==============================================================================
@export_group("Shop Prices (Bits)")
@export var hp_upgrade_cost: int = 2
@export var slash_upgrade_cost: int = 3
@export var cooldown_upgrade_cost: int = 3

@export_group("Upgrade Amounts")
@export var hp_bonus: int = 1
@export var slash_damage_bonus: int = 1
@export var cooldown_multiplier: float = 0.80 # 20% faster cooldowns per purchase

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
var _status_label: Label

var _hp_button: Button
var _slash_button: Button
var _cd_button: Button

var _hp_desc: Label
var _slash_desc: Label
var _cd_desc: Label

var _hp_cost_label: Label
var _slash_cost_label: Label
var _cd_cost_label: Label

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
					_buy_hp_upgrade()
					get_viewport().set_input_as_handled()
			KEY_2:
				if _shop_open:
					_buy_slash_upgrade()
					get_viewport().set_input_as_handled()
			KEY_3:
				if _shop_open:
					_buy_cooldown_upgrade()
					get_viewport().set_input_as_handled()
			KEY_ESCAPE:
				if _shop_open:
					_set_shop_open(false)
					get_viewport().set_input_as_handled()
			KEY_A, KEY_S, KEY_D, KEY_SHIFT:
				if _shop_open:
					get_viewport().set_input_as_handled()

# ==============================================================================
# 4. SHOP LOGIC & STAT UPGRADES
# ==============================================================================
func _set_shop_open(open: bool) -> void:
	_shop_open = open
	_center_box.visible = _shop_open
	_prompt_label.visible = _player_in_range and not _shop_open
	if _shop_open:
		_status_label.text = "Spend Bits to upgrade Patch! [Press 1, 2, 3 or Click]"
		_refresh_buttons()

func _toggle_shop() -> void:
	_set_shop_open(not _shop_open)

func _get_hp_cost() -> int:
	var gs := get_node_or_null("/root/GameState")
	if gs != null and gs.has_method("get_hp_upgrade_cost"):
		return gs.get_hp_upgrade_cost()
	return hp_upgrade_cost

func _get_slash_cost() -> int:
	var gs := get_node_or_null("/root/GameState")
	if gs != null and gs.has_method("get_slash_upgrade_cost"):
		return gs.get_slash_upgrade_cost()
	return slash_upgrade_cost

func _get_cd_cost() -> int:
	var gs := get_node_or_null("/root/GameState")
	if gs != null and gs.has_method("get_cooldown_upgrade_cost"):
		return gs.get_cooldown_upgrade_cost()
	return cooldown_upgrade_cost

func _buy_hp_upgrade() -> void:
	var cost: int = _get_hp_cost()
	if _patch.coins < cost:
		AudioManager.play_sfx("shop_deny", -1.5, 1.0, 0.03)
		_status_label.text = "Not enough Bits! Need %d Bits." % cost
		return
	var gs := get_node_or_null("/root/GameState")
	if gs != null and gs.has_method("purchase_hp_upgrade"):
		gs.purchase_hp_upgrade(_patch)
	else:
		_patch.add_coins(-cost)
		_patch.max_hp += hp_bonus
		_patch.hp = _patch.max_hp
		_patch.health_changed.emit(_patch.hp, _patch.max_hp)
		hp_upgrade_cost += 1
	AudioManager.play_sfx("shop_buy", -1.0, 1.0, 0.03)
	_status_label.text = "Firewall Shell upgraded! Max HP: %d" % _patch.max_hp
	_refresh_buttons()

func _buy_slash_upgrade() -> void:
	var cost: int = _get_slash_cost()
	if _patch.coins < cost:
		AudioManager.play_sfx("shop_deny", -1.5, 1.0, 0.03)
		_status_label.text = "Not enough Bits! Need %d Bits." % cost
		return
	var gs := get_node_or_null("/root/GameState")
	if gs != null and gs.has_method("purchase_slash_upgrade"):
		gs.purchase_slash_upgrade(_patch)
	else:
		_patch.add_coins(-cost)
		_patch.slash_min_damage += slash_damage_bonus
		_patch.slash_max_damage += slash_damage_bonus
		_patch.bolt_min_damage += slash_damage_bonus
		_patch.bolt_max_damage += slash_damage_bonus
		_patch.nova_min_damage += slash_damage_bonus * 2
		_patch.nova_max_damage += slash_damage_bonus * 2
		slash_upgrade_cost += 2
	AudioManager.play_sfx("shop_buy", -1.0, 1.0, 0.03)
	_status_label.text = "Patch Blade upgraded! Slash: %d-%d DMG" % [_patch.slash_min_damage, _patch.slash_max_damage]
	_refresh_buttons()

func _buy_cooldown_upgrade() -> void:
	var cost: int = _get_cd_cost()
	if _patch.coins < cost:
		AudioManager.play_sfx("shop_deny", -1.5, 1.0, 0.03)
		_status_label.text = "Not enough Bits! Need %d Bits." % cost
		return
	var gs := get_node_or_null("/root/GameState")
	if gs != null and gs.has_method("purchase_cooldown_upgrade"):
		gs.purchase_cooldown_upgrade(_patch)
	else:
		_patch.add_coins(-cost)
		_patch.dash_cooldown = max(_patch.dash_cooldown * cooldown_multiplier, 0.12)
		_patch.slash_cooldown = max(_patch.slash_cooldown * cooldown_multiplier, 0.10)
		_patch.bolt_cooldown = max(_patch.bolt_cooldown * cooldown_multiplier, 0.45)
		_patch.nova_cooldown = max(_patch.nova_cooldown * cooldown_multiplier, 2.50)
		cooldown_upgrade_cost += 2
	AudioManager.play_sfx("shop_buy", -1.0, 1.0, 0.03)
	_status_label.text = "Turbo Clock upgraded! Cooldowns reduced by 20%%."
	_refresh_buttons()

func _refresh_buttons() -> void:
	var has_patch: bool = _patch != null and is_instance_valid(_patch)
	var bits: int = _patch.coins if has_patch else 0
	var min_dmg: int = _patch.slash_min_damage if has_patch else 1
	var max_dmg: int = _patch.slash_max_damage if has_patch else 3

	var hp_cost: int = _get_hp_cost()
	var slash_cost: int = _get_slash_cost()
	var cd_cost: int = _get_cd_cost()

	_hp_desc.text = "[1] FIREWALL SHELL\n+%d Max HP & Full Heal" % hp_bonus
	_hp_cost_label.text = "%d BITS" % hp_cost
	_hp_button.disabled = bits < hp_cost

	_slash_desc.text = "[2] PATCH BLADE\n+%d Attack Power (Slash %d-%d DMG)" % [slash_damage_bonus, min_dmg, max_dmg]
	_slash_cost_label.text = "%d BITS" % slash_cost
	_slash_button.disabled = bits < slash_cost

	_cd_desc.text = "[3] TURBO CLOCK\n-20%% Cooldown on Dash & Skills"
	_cd_cost_label.text = "%d BITS" % cd_cost
	_cd_button.disabled = bits < cd_cost
	
func _on_body_entered(body: Node2D) -> void:
	if body.name == "Patch":
		_patch = body
		_player_in_range = true
		if not _shop_open:
			_prompt_label.visible = true

func _on_body_exited(body: Node2D) -> void:
	if body.name == "Patch":
		_player_in_range = false
		_prompt_label.visible = false
		if _shop_open:
			_set_shop_open(false)

# ==============================================================================
# 5. POLISHED UI BUILDER (Full-rect CenterContainer + anchored button rows)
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
	shop_panel.custom_minimum_size = Vector2(580, 0)

	var style := StyleBoxFlat.new()
	style.bg_color = Color("#181B26", 0.96)
	style.border_color = Color("#2EC4B6")
	style.set_border_width_all(3)
	style.set_corner_radius_all(10)
	style.set_content_margin_all(20)
	shop_panel.add_theme_stylebox_override("panel", style)
	_center_box.add_child(shop_panel)

	var main_vbox := VBoxContainer.new()
	main_vbox.add_theme_constant_override("separation", 12)
	shop_panel.add_child(main_vbox)

	var header_hbox := HBoxContainer.new()
	main_vbox.add_child(header_hbox)

	var title := Label.new()
	title.text = "BYTE'S UPGRADE TERMINAL"
	title.modulate = Color("#2EC4B6")
	title.add_theme_font_size_override("font_size", 18)
	header_hbox.add_child(title)

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header_hbox.add_child(spacer)

	var close_hint := Label.new()
	close_hint.text = "[E / Esc: Close]"
	close_hint.modulate = Color("#7CF5FF")
	header_hbox.add_child(close_hint)

	_status_label = Label.new()
	_status_label.text = "Spend Bits to upgrade Patch!"
	_status_label.modulate = Color("#FFC93C")
	main_vbox.add_child(_status_label)

	var items_vbox := VBoxContainer.new()
	items_vbox.add_theme_constant_override("separation", 10)
	main_vbox.add_child(items_vbox)

	var hp_row := _create_shop_row(items_vbox, Rect2(40, 350, 290, 290), Color("#7CF5FF"), _buy_hp_upgrade)
	_hp_button = hp_row["button"]
	_hp_desc = hp_row["desc"]
	_hp_cost_label = hp_row["cost"]

	var slash_row := _create_shop_row(items_vbox, Rect2(365, 350, 290, 290), Color("#FFC93C"), _buy_slash_upgrade)
	_slash_button = slash_row["button"]
	_slash_desc = slash_row["desc"]
	_slash_cost_label = slash_row["cost"]

	var cd_row := _create_shop_row(items_vbox, Rect2(685, 350, 290, 290), Color("#2EC4B6"), _buy_cooldown_upgrade)
	_cd_button = cd_row["button"]
	_cd_desc = cd_row["desc"]
	_cd_cost_label = cd_row["cost"]

func _create_shop_row(parent: Node, icon_rect: Rect2, fallback_color: Color, on_click: Callable) -> Dictionary:
	var btn := Button.new()
	btn.custom_minimum_size = Vector2(0, 76)
	btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	btn.pressed.connect(on_click)
	btn.mouse_entered.connect(func() -> void: AudioManager.play_sfx("ui_hover", -5.0, 1.0, 0.03))

	var btn_style := StyleBoxFlat.new()
	btn_style.bg_color = Color("#232836")
	btn_style.border_color = Color("#2EC4B6", 0.6)
	btn_style.set_border_width_all(2)
	btn_style.set_corner_radius_all(6)
	btn.add_theme_stylebox_override("normal", btn_style)

	var hover_style := btn_style.duplicate()
	hover_style.bg_color = Color("#2C3346")
	hover_style.border_color = Color("#FFC93C")
	btn.add_theme_stylebox_override("hover", hover_style)

	var disabled_style := btn_style.duplicate()
	disabled_style.bg_color = Color("#1A1D26")
	disabled_style.border_color = Color("#3A3E4B")
	btn.add_theme_stylebox_override("disabled", disabled_style)

	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.add_theme_constant_override("margin_left", 12)
	margin.add_theme_constant_override("margin_right", 14)
	margin.add_theme_constant_override("margin_top", 8)
	margin.add_theme_constant_override("margin_bottom", 8)
	btn.add_child(margin)

	var hbox := HBoxContainer.new()
	hbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hbox.add_theme_constant_override("separation", 14)
	margin.add_child(hbox)

	if icons_texture != null:
		var tex_rect := TextureRect.new()
		tex_rect.custom_minimum_size = Vector2(56, 56)
		tex_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tex_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		tex_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var atlas := AtlasTexture.new()
		atlas.atlas = icons_texture
		atlas.region = icon_rect
		tex_rect.texture = atlas
		hbox.add_child(tex_rect)
	else:
		var badge := ColorRect.new()
		badge.custom_minimum_size = Vector2(56, 56)
		badge.color = fallback_color
		badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
		hbox.add_child(badge)

	var desc_label := Label.new()
	desc_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	desc_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	desc_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	desc_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hbox.add_child(desc_label)

	var cost_lbl := Label.new()
	cost_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	cost_lbl.modulate = Color("#FFC93C")
	cost_lbl.add_theme_font_size_override("font_size", 15)
	cost_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hbox.add_child(cost_lbl)

	parent.add_child(btn)
	return {
		"button": btn,
		"desc": desc_label,
		"cost": cost_lbl,
	}
