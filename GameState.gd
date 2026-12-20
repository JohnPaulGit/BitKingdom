extends Node

signal health_shards_changed(current_shards: int, shards_per_hp: int)

const SAVE_PATH: String = "user://save.cfg"

# Base stats matching Patch.gd & Byte.gd defaults
const BASE_MAX_HP: int = 3
const BASE_SLASH_MIN: int = 1
const BASE_SLASH_MAX: int = 3
const BASE_BOLT_MIN: int = 1
const BASE_BOLT_MAX: int = 2
const BASE_NOVA_MIN: int = 5
const BASE_NOVA_MAX: int = 8

const BASE_DASH_COOLDOWN: float = 0.42
const BASE_SLASH_COOLDOWN: float = 0.32
const BASE_BOLT_COOLDOWN: float = 1.85
const BASE_NOVA_COOLDOWN: float = 9.00

const BASE_MOVE_SPEED: float = 260.0
const BASE_DASH_SPEED: float = 640.0
const BASE_SLASH_REACH: float = 70.0
const BASE_SLASH_RADIUS: float = 96.0
const BASE_NOVA_RADIUS: float = 235.0
const BASE_BOLT_MAX_ACTIVE: int = 2

const HP_BASE_COST: int = 2
const HP_COST_STEP: int = 1
const HP_MAX_LEVEL: int = 6

const SLASH_BASE_COST: int = 3
const SLASH_COST_STEP: int = 2
const SLASH_MAX_LEVEL: int = 6

const COOLDOWN_BASE_COST: int = 3
const COOLDOWN_COST_STEP: int = 2
const COOLDOWN_MAX_LEVEL: int = 5
const COOLDOWN_MULTIPLIER: float = 0.80

const SPEED_BASE_COST: int = 3
const SPEED_COST_STEP: int = 2
const SPEED_MAX_LEVEL: int = 4

const AMP_BASE_COST: int = 4
const AMP_COST_STEP: int = 2
const AMP_MAX_LEVEL: int = 3

const REPAIR_COST: int = 2
const DEFAULT_SHARDS_PER_HP: int = 4

# --- Persistent Campaign, Skill & Upgrade State ---
var coins: int = 0
var hp_upgrade_level: int = 0
var slash_upgrade_level: int = 0
var cooldown_upgrade_level: int = 0
var speed_upgrade_level: int = 0
var amp_upgrade_level: int = 0
var unlocked_sector: int = 1
var cleared_sectors: Array[int] = []
var unlocked_data_bolt: bool = false
var unlocked_debug_nova: bool = false
var menu_bonus_claimed: bool = false
var is_replay_run: bool = false
var _menu_bonus_used_this_run: bool = false
var _committed: Dictionary = {}

# --- Active Run Health Shards (in-memory only; persists across sector transitions) ---
var health_shards: int = 0
var health_shards_per_hp: int = DEFAULT_SHARDS_PER_HP

# --- Active Run Checkpoint (in-memory only; survives RETRY, cleared on exit/launch/clear) ---
var active_checkpoint_sector: int = 0
var active_checkpoint_pos: Vector2 = Vector2.ZERO

# --- Scene Transition State ---
var pending_menu_bonus_bits: int = 0
var pending_level_drop_in: bool = false
var _is_transitioning: bool = false

var _overlay_layer: CanvasLayer
var _fade_rect: ColorRect
var _flash_bar: ColorRect


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	load_progress()
	_capture_committed_snapshot()
	_build_transition_overlay()


# ==============================================================================
# 1. PERSISTENT STATS & BYTE SHOP UPGRADES
# ==============================================================================
func get_max_hp() -> int:
	return BASE_MAX_HP + hp_upgrade_level

func get_slash_min_damage() -> int:
	return BASE_SLASH_MIN + slash_upgrade_level

func get_slash_max_damage() -> int:
	return BASE_SLASH_MAX + slash_upgrade_level

func get_bolt_min_damage() -> int:
	return BASE_BOLT_MIN + int(slash_upgrade_level / 2.0)

func get_bolt_max_damage() -> int:
	return BASE_BOLT_MAX + int((slash_upgrade_level + 1) / 2.0)

func get_nova_min_damage() -> int:
	return BASE_NOVA_MIN + slash_upgrade_level * 2

func get_nova_max_damage() -> int:
	return BASE_NOVA_MAX + slash_upgrade_level * 2

func get_dash_cooldown() -> float:
	return max(BASE_DASH_COOLDOWN * pow(COOLDOWN_MULTIPLIER, cooldown_upgrade_level), 0.12)

func get_slash_cooldown() -> float:
	return max(BASE_SLASH_COOLDOWN * pow(COOLDOWN_MULTIPLIER, cooldown_upgrade_level), 0.10)

func get_bolt_cooldown() -> float:
	return max(BASE_BOLT_COOLDOWN * pow(COOLDOWN_MULTIPLIER, cooldown_upgrade_level), 0.45)

func get_nova_cooldown() -> float:
	return max(BASE_NOVA_COOLDOWN * pow(COOLDOWN_MULTIPLIER, cooldown_upgrade_level), 2.50)

func get_move_speed() -> float:
	return BASE_MOVE_SPEED * (1.0 + 0.12 * speed_upgrade_level)

func get_dash_speed() -> float:
	return BASE_DASH_SPEED * (1.0 + 0.10 * speed_upgrade_level)

func get_slash_reach() -> float:
	return BASE_SLASH_REACH * (1.0 + 0.12 * amp_upgrade_level)

func get_slash_radius() -> float:
	return BASE_SLASH_RADIUS * (1.0 + 0.12 * amp_upgrade_level)

func get_nova_radius() -> float:
	return BASE_NOVA_RADIUS * (1.0 + 0.18 * amp_upgrade_level)

func get_bolt_max_active() -> int:
	return BASE_BOLT_MAX_ACTIVE + (1 if amp_upgrade_level >= 2 else 0)

func get_hp_upgrade_cost() -> int:
	return HP_BASE_COST + hp_upgrade_level * HP_COST_STEP

func get_slash_upgrade_cost() -> int:
	return SLASH_BASE_COST + slash_upgrade_level * SLASH_COST_STEP

func get_cooldown_upgrade_cost() -> int:
	return COOLDOWN_BASE_COST + cooldown_upgrade_level * COOLDOWN_COST_STEP

func get_speed_upgrade_cost() -> int:
	return SPEED_BASE_COST + speed_upgrade_level * SPEED_COST_STEP

func get_amp_upgrade_cost() -> int:
	return AMP_BASE_COST + amp_upgrade_level * AMP_COST_STEP

func get_repair_cost() -> int:
	return REPAIR_COST


func apply_to_patch(patch: Node, heal_to_full: bool = false) -> void:
	if patch == null or not is_instance_valid(patch):
		return
	health_shards_per_hp = DEFAULT_SHARDS_PER_HP
	patch.max_hp = get_max_hp()
	if heal_to_full:
		patch.hp = patch.max_hp
		if "hp_quarters" in patch:
			patch.hp_quarters = 0
		health_shards = 0
	else:
		patch.hp = min(int(patch.hp), patch.max_hp)
		if int(patch.hp) >= int(patch.max_hp):
			health_shards = 0
	health_shards = maxi(health_shards, 0) % health_shards_per_hp
	patch.set_meta("health_shards", health_shards)
	patch.set_meta("health_shards_per_hp", health_shards_per_hp)
	patch.coins = coins
	patch.slash_min_damage = get_slash_min_damage()
	patch.slash_max_damage = get_slash_max_damage()
	patch.bolt_min_damage = get_bolt_min_damage()
	patch.bolt_max_damage = get_bolt_max_damage()
	patch.nova_min_damage = get_nova_min_damage()
	patch.nova_max_damage = get_nova_max_damage()
	patch.dash_cooldown = get_dash_cooldown()
	patch.slash_cooldown = get_slash_cooldown()
	patch.bolt_cooldown = get_bolt_cooldown()
	patch.nova_cooldown = get_nova_cooldown()
	patch.move_speed = get_move_speed()
	patch.dash_speed = get_dash_speed()
	patch.slash_reach = get_slash_reach()
	patch.slash_radius = get_slash_radius()
	patch.nova_radius = get_nova_radius()
	patch.bolt_max_active = get_bolt_max_active()
	patch.has_data_bolt = unlocked_data_bolt
	patch.has_debug_nova = unlocked_debug_nova
	if patch.has_signal("health_changed"):
		patch.health_changed.emit(patch.hp, patch.max_hp)
	if patch.has_signal("health_quarters_changed"):
		patch.health_quarters_changed.emit(patch.hp, patch.max_hp, int(patch.get("hp_quarters")) if "hp_quarters" in patch else 0)
	if patch.has_signal("coins_changed"):
		patch.coins_changed.emit(patch.coins)
	if patch.has_signal("skills_unlocked_changed"):
		patch.skills_unlocked_changed.emit(patch.has_data_bolt, patch.has_debug_nova)
	health_shards_changed.emit(health_shards, health_shards_per_hp)


func unlock_data_bolt(patch: Node = null) -> void:
	unlocked_data_bolt = true
	if patch != null and is_instance_valid(patch) and patch.has_method("unlock_skill"):
		patch.unlock_skill("data_bolt")


func unlock_debug_nova(patch: Node = null) -> void:
	unlocked_debug_nova = true
	if patch != null and is_instance_valid(patch) and patch.has_method("unlock_skill"):
		patch.unlock_skill("debug_nova")


func set_coins(new_amount: int) -> void:
	coins = max(new_amount, 0)


func set_health_shards(amount: int, _per_hp: int = -1, patch: Node = null) -> void:
	health_shards_per_hp = DEFAULT_SHARDS_PER_HP
	var raw: int = maxi(amount, 0)
	var should_heal: bool = raw == health_shards_per_hp
	health_shards = raw % health_shards_per_hp
	if patch != null and is_instance_valid(patch):
		if should_heal and patch.has_method("heal") and int(patch.hp) < int(patch.max_hp):
			patch.set_meta("health_shards", 0)
			patch.set_meta("health_shards_per_hp", health_shards_per_hp)
			patch.heal(1)
		if int(patch.hp) >= int(patch.max_hp):
			health_shards = 0
		patch.set_meta("health_shards", health_shards)
		patch.set_meta("health_shards_per_hp", health_shards_per_hp)
	health_shards_changed.emit(health_shards, health_shards_per_hp)


func clear_health_shards(patch: Node = null) -> void:
	set_health_shards(0, -1, patch)


func purchase_hp_upgrade(patch: Node) -> bool:
	if hp_upgrade_level >= HP_MAX_LEVEL:
		return false
	var cost: int = get_hp_upgrade_cost()
	if coins < cost:
		return false
	hp_upgrade_level += 1
	patch.add_coins(-cost)
	apply_to_patch(patch, true)
	return true


func purchase_slash_upgrade(patch: Node) -> bool:
	if slash_upgrade_level >= SLASH_MAX_LEVEL:
		return false
	var cost: int = get_slash_upgrade_cost()
	if coins < cost:
		return false
	slash_upgrade_level += 1
	patch.add_coins(-cost)
	apply_to_patch(patch, false)
	return true


func purchase_cooldown_upgrade(patch: Node) -> bool:
	if cooldown_upgrade_level >= COOLDOWN_MAX_LEVEL:
		return false
	var cost: int = get_cooldown_upgrade_cost()
	if coins < cost:
		return false
	cooldown_upgrade_level += 1
	patch.add_coins(-cost)
	apply_to_patch(patch, false)
	return true


func purchase_speed_upgrade(patch: Node) -> bool:
	if speed_upgrade_level >= SPEED_MAX_LEVEL:
		return false
	var cost: int = get_speed_upgrade_cost()
	if coins < cost:
		return false
	speed_upgrade_level += 1
	patch.add_coins(-cost)
	apply_to_patch(patch, false)
	return true


func purchase_amp_upgrade(patch: Node) -> bool:
	if amp_upgrade_level >= AMP_MAX_LEVEL:
		return false
	var cost: int = get_amp_upgrade_cost()
	if coins < cost:
		return false
	amp_upgrade_level += 1
	patch.add_coins(-cost)
	apply_to_patch(patch, false)
	return true


func purchase_repair(patch: Node) -> bool:
	if patch == null or not is_instance_valid(patch):
		return false
	if int(patch.hp) >= int(patch.max_hp):
		return false
	var cost: int = get_repair_cost()
	if coins < cost:
		return false
	patch.add_coins(-cost)
	patch.heal(int(patch.max_hp))
	clear_health_shards(patch)
	return true


# ==============================================================================
# 2. ACTIVE RUN CHECKPOINT
# ==============================================================================
func set_active_checkpoint(sector_num: int, pos: Vector2) -> void:
	active_checkpoint_sector = sector_num
	active_checkpoint_pos = pos


func get_active_checkpoint(sector_num: int) -> Vector2:
	return active_checkpoint_pos if active_checkpoint_sector == sector_num else Vector2.ZERO


func clear_active_checkpoint() -> void:
	active_checkpoint_sector = 0
	active_checkpoint_pos = Vector2.ZERO


# ==============================================================================
# 3. SECTOR PROGRESSION & SAVE / LOAD
# ==============================================================================
func _capture_committed_snapshot() -> void:
	_committed = {
		"coins": coins,
		"hp_upgrade_level": hp_upgrade_level,
		"slash_upgrade_level": slash_upgrade_level,
		"cooldown_upgrade_level": cooldown_upgrade_level,
		"speed_upgrade_level": speed_upgrade_level,
		"amp_upgrade_level": amp_upgrade_level,
		"unlocked_data_bolt": unlocked_data_bolt,
		"unlocked_debug_nova": unlocked_debug_nova,
		"menu_bonus_claimed": menu_bonus_claimed,
	}


func rollback_uncommitted() -> void:
	if _committed.is_empty():
		return
	coins = int(_committed.get("coins", 0))
	hp_upgrade_level = int(_committed.get("hp_upgrade_level", 0))
	slash_upgrade_level = int(_committed.get("slash_upgrade_level", 0))
	cooldown_upgrade_level = int(_committed.get("cooldown_upgrade_level", 0))
	speed_upgrade_level = int(_committed.get("speed_upgrade_level", 0))
	amp_upgrade_level = int(_committed.get("amp_upgrade_level", 0))
	unlocked_data_bolt = bool(_committed.get("unlocked_data_bolt", false))
	unlocked_debug_nova = bool(_committed.get("unlocked_debug_nova", false))
	menu_bonus_claimed = bool(_committed.get("menu_bonus_claimed", false))
	pending_menu_bonus_bits = 0
	_menu_bonus_used_this_run = false


func prepare_sector_launch(sector_num: int) -> void:
	rollback_uncommitted()
	clear_active_checkpoint()
	clear_health_shards()
	is_replay_run = is_sector_cleared(sector_num)


func sync_active_sector(sector_num: int) -> void:
	is_replay_run = is_sector_cleared(sector_num)


func unlock_sector(sector_num: int) -> void:
	var clamped: int = clamp(sector_num, 1, 4)
	if clamped > unlocked_sector:
		unlocked_sector = clamped
		save_progress()


func mark_sector_cleared(sector_num: int) -> void:
	var clamped: int = clamp(sector_num, 1, 4)
	var is_first_clear: bool = not cleared_sectors.has(clamped)
	clear_active_checkpoint()
	if is_first_clear and not is_replay_run:
		cleared_sectors.append(clamped)
		if clamped < 4:
			unlocked_sector = max(unlocked_sector, clamped + 1)
		if _menu_bonus_used_this_run:
			menu_bonus_claimed = true
			_menu_bonus_used_this_run = false
		_capture_committed_snapshot()
		save_progress()


func is_sector_unlocked(sector_num: int) -> bool:
	return sector_num <= unlocked_sector


func is_sector_cleared(sector_num: int) -> bool:
	return cleared_sectors.has(sector_num)


func save_progress() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("player", "coins", coins)
	cfg.set_value("player", "hp_upgrade_level", hp_upgrade_level)
	cfg.set_value("player", "slash_upgrade_level", slash_upgrade_level)
	cfg.set_value("player", "cooldown_upgrade_level", cooldown_upgrade_level)
	cfg.set_value("player", "speed_upgrade_level", speed_upgrade_level)
	cfg.set_value("player", "amp_upgrade_level", amp_upgrade_level)
	cfg.set_value("player", "menu_bonus_claimed", menu_bonus_claimed)
	cfg.set_value("skills", "data_bolt", unlocked_data_bolt)
	cfg.set_value("skills", "debug_nova", unlocked_debug_nova)
	cfg.set_value("campaign", "unlocked_sector", unlocked_sector)
	cfg.set_value("campaign", "cleared_sectors", cleared_sectors)
	cfg.save(SAVE_PATH)


func load_progress() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SAVE_PATH) != OK:
		return
	coins = max(int(cfg.get_value("player", "coins", 0)), 0)
	hp_upgrade_level = max(int(cfg.get_value("player", "hp_upgrade_level", 0)), 0)
	slash_upgrade_level = max(int(cfg.get_value("player", "slash_upgrade_level", 0)), 0)
	cooldown_upgrade_level = max(int(cfg.get_value("player", "cooldown_upgrade_level", 0)), 0)
	speed_upgrade_level = max(int(cfg.get_value("player", "speed_upgrade_level", 0)), 0)
	amp_upgrade_level = max(int(cfg.get_value("player", "amp_upgrade_level", 0)), 0)
	menu_bonus_claimed = bool(cfg.get_value("player", "menu_bonus_claimed", false))
	unlocked_sector = clamp(int(cfg.get_value("campaign", "unlocked_sector", 1)), 1, 4)

	cleared_sectors.clear()
	var saved_cleared = cfg.get_value("campaign", "cleared_sectors", [])
	if saved_cleared is Array:
		for entry in saved_cleared:
			var n: int = int(entry)
			if n >= 1 and n <= 4 and not cleared_sectors.has(n):
				cleared_sectors.append(n)

	if cfg.has_section("skills"):
		unlocked_data_bolt = bool(cfg.get_value("skills", "data_bolt", false))
		unlocked_debug_nova = bool(cfg.get_value("skills", "debug_nova", false))
	else:
		unlocked_data_bolt = cleared_sectors.has(2)
		unlocked_debug_nova = cleared_sectors.has(3)


func reset_save() -> void:
	coins = 0
	hp_upgrade_level = 0
	slash_upgrade_level = 0
	cooldown_upgrade_level = 0
	speed_upgrade_level = 0
	amp_upgrade_level = 0
	menu_bonus_claimed = false
	is_replay_run = false
	_menu_bonus_used_this_run = false
	unlocked_sector = 1
	cleared_sectors.clear()
	unlocked_data_bolt = false
	unlocked_debug_nova = false
	clear_active_checkpoint()
	clear_health_shards()
	_capture_committed_snapshot()
	save_progress()


# ==============================================================================
# 4. SCENE TRANSITION CURTAIN
# ==============================================================================
func _build_transition_overlay() -> void:
	_overlay_layer = CanvasLayer.new()
	_overlay_layer.layer = 100
	add_child(_overlay_layer)

	_fade_rect = ColorRect.new()
	_fade_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	_fade_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fade_rect.color = Color("#0B0E17", 0.0)
	_fade_rect.visible = false
	_overlay_layer.add_child(_fade_rect)

	_flash_bar = ColorRect.new()
	_flash_bar.set_anchors_preset(Control.PRESET_HCENTER_WIDE)
	_flash_bar.anchor_top = 0.5
	_flash_bar.anchor_bottom = 0.5
	_flash_bar.offset_top = -18.0
	_flash_bar.offset_bottom = 18.0
	_flash_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_flash_bar.color = Color("#7CF5FF", 0.0)
	_flash_bar.visible = false
	_overlay_layer.add_child(_flash_bar)


func transition_to_scene(scene_path: String, bonus_bits: int = 0, use_drop_in: bool = true) -> void:
	if _is_transitioning:
		return
	_is_transitioning = true
	rollback_uncommitted()
	clear_active_checkpoint()
	var allow_bonus: bool = not menu_bonus_claimed and not is_replay_run
	pending_menu_bonus_bits = max(bonus_bits, 0) if allow_bonus else 0
	pending_level_drop_in = use_drop_in

	_fade_rect.visible = true
	_fade_rect.color.a = 0.0
	_flash_bar.visible = true
	_flash_bar.offset_top = -18.0
	_flash_bar.offset_bottom = 18.0
	_flash_bar.color.a = 0.0

	var out_tween := create_tween()
	out_tween.tween_property(_fade_rect, "color:a", 1.0, 0.26).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	out_tween.parallel().tween_property(_flash_bar, "color:a", 0.9, 0.14)
	out_tween.tween_property(_flash_bar, "offset_top", -1.0, 0.14)
	out_tween.parallel().tween_property(_flash_bar, "offset_bottom", 1.0, 0.14)
	out_tween.parallel().tween_property(_flash_bar, "color:a", 0.0, 0.16)
	await out_tween.finished

	_flash_bar.visible = false
	get_tree().paused = false
	get_tree().change_scene_to_file(scene_path)

	await get_tree().process_frame

	var in_tween := create_tween()
	in_tween.tween_property(_fade_rect, "color:a", 0.0, 0.28).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	await in_tween.finished

	_fade_rect.visible = false
	_is_transitioning = false


func consume_menu_bonus_bits() -> int:
	var bits: int = pending_menu_bonus_bits
	pending_menu_bonus_bits = 0
	if bits > 0:
		_menu_bonus_used_this_run = true
	return bits


func consume_level_drop_in() -> bool:
	var should_drop: bool = pending_level_drop_in
	pending_level_drop_in = false
	return should_drop
