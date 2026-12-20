extends Node2D

# ==============================================================================
# 1. TUNABLE SETTINGS (Edit these lines in Godot's Inspector panel)
# ==============================================================================
@export var npc_name: String = "Elder Root"
@export_multiline var dialogue_lines: Array[String] = [
	"Welcome to Boot Meadow, Patch! Lord Glitch's corruption is spreading fast.",
	"Use [A] Cursor Slash to patch the Glitch Bugs, or [Shift] to Dash across wide gaps.",
	"Find Skill Modules in deeper sectors to unlock new powers, and spend Bits with Byte!"
]
@export var auto_open_once: bool = false
@export var lock_player_during_dialogue: bool = true

# ==============================================================================
# 2. NODE REFERENCES & LIVE STATE
# ==============================================================================
@onready var sprite: AnimatedSprite2D = $AnimatedSprite2D
@onready var interact_zone: Area2D = $InteractZone

var _patch: Node2D = null
var _locked_patch: Node2D = null
var _player_in_range: bool = false
var _is_talking: bool = false
var _auto_opened: bool = false
var _line_index: int = 0

var _prompt_label: Label
var _dialogue_layer: CanvasLayer
var _dialogue_panel: PanelContainer
var _name_label: Label
var _text_label: Label

# ==============================================================================
# 3. BUILT-IN GODOT LOOP
# ==============================================================================
func _ready() -> void:
	sprite.play(&"Idle")
	_build_prompt()
	_build_dialogue_box()

	interact_zone.body_entered.connect(_on_body_entered)
	interact_zone.body_exited.connect(_on_body_exited)

func _exit_tree() -> void:
	_unlock_patch()

func _unhandled_input(event: InputEvent) -> void:
	if not _player_in_range and not _is_talking:
		return

	if event is InputEventKey and event.pressed and not event.echo:
		if event.physical_keycode == KEY_E:
			_advance_dialogue()
			get_viewport().set_input_as_handled()
		elif event.physical_keycode == KEY_ESCAPE and _is_talking:
			_close_dialogue()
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
		_prompt_label.visible = false
		_dialogue_panel.visible = true
		_lock_patch()
		_show_current_line()
	else:
		_line_index += 1
		if _line_index >= dialogue_lines.size():
			_close_dialogue()
		else:
			_show_current_line()

func _show_current_line() -> void:
	AudioManager.play_sfx("dialogue_blip", -3.0, 1.0, 0.08)
	_name_label.text = npc_name
	var is_last: bool = _line_index == dialogue_lines.size() - 1
	var hint: String = "  [E: Close]" if is_last else "  [E: Next]"
	_text_label.text = dialogue_lines[_line_index] + "\n" + hint

func _close_dialogue() -> void:
	_is_talking = false
	_line_index = 0
	_dialogue_panel.visible = false
	_unlock_patch()
	_prompt_label.visible = _player_in_range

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
		if body.get("is_dead") == true or body.get("is_dropping_in") == true:
			_prompt_label.visible = true
			return
		_auto_opened = true
		_advance_dialogue()
		return

	if not _is_talking:
		_prompt_label.visible = true

func _on_body_exited(body: Node2D) -> void:
	if body.name != "Patch":
		return
	_player_in_range = false
	_prompt_label.visible = false
	if _is_talking:
		_close_dialogue()

# ==============================================================================
# 5. FLAT UI BUILDERS (Zero external textures needed)
# ==============================================================================
func _build_prompt() -> void:
	_prompt_label = Label.new()
	_prompt_label.text = "[E] Talk"
	_prompt_label.position = Vector2(-28.0, -96.0)
	_prompt_label.modulate = Color("#7CF5FF")
	_prompt_label.visible = false
	add_child(_prompt_label)

func _build_dialogue_box() -> void:
	_dialogue_layer = CanvasLayer.new()
	_dialogue_layer.layer = 10
	add_child(_dialogue_layer)

	_dialogue_panel = PanelContainer.new()
	_dialogue_panel.visible = false
	_dialogue_panel.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	_dialogue_panel.offset_left = 140.0
	_dialogue_panel.offset_right = -140.0
	_dialogue_panel.offset_top = -150.0
	_dialogue_panel.offset_bottom = -24.0

	var style := StyleBoxFlat.new()
	style.bg_color = Color("#1F2937")
	style.border_color = Color("#2FA37A")
	style.set_border_width_all(3)
	style.set_corner_radius_all(8)
	style.set_content_margin_all(16)
	_dialogue_panel.add_theme_stylebox_override("panel", style)
	_dialogue_layer.add_child(_dialogue_panel)

	var vbox := VBoxContainer.new()
	_dialogue_panel.add_child(vbox)

	_name_label = Label.new()
	_name_label.modulate = Color("#7CF5FF")
	vbox.add_child(_name_label)

	_text_label = Label.new()
	_text_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vbox.add_child(_text_label)
