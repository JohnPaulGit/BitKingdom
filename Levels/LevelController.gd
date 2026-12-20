extends Node2D

const BIT_SCENE_PATH: String = "res://Items/Bit.tscn"
const TILES_SVG_PATH: String = "res://Assets/BitKingdom_Tiles.svg"
const LORD_GLITCH_SCENE_PATH: String = "res://Enemy/LordGlitch.tscn"


const SECTOR_SCENES: Dictionary = {
	1: "res://Levels/Level1_BootMeadow.tscn",
	2: "res://Levels/Level2_MemoryBus.tscn",
	3: "res://Levels/Level3_OverclockCore.tscn",
	4: "res://Levels/Level4_KernelCitadel.tscn",
}

# Tile atlas coordinates in BitKingdom_Tiles.svg (Row 4)
const TILE_SPIKES_UP := Vector2i(0, 4)
const TILE_SPIKES_DOWN := Vector2i(1, 4)
const TILE_CHECKPOINT_OFF := Vector2i(4, 4)
const TILE_CHECKPOINT_ON := Vector2i(5, 4)
const TILE_GLITCH_CRATE := Vector2i(8, 4)

@export var sector_number: int = 0 # 0 = auto-detect from node name
@export var next_scene_path: String = "" # Empty = auto-pick next sector
@export var pit_margin_px: float = 96.0

@onready var _terrain: TileMapLayer = get_node_or_null("Terrain") as TileMapLayer
@onready var _decor_bg: TileMapLayer = get_node_or_null("DecorBG") as TileMapLayer
@onready var _hazards: TileMapLayer = get_node_or_null("Hazards") as TileMapLayer
@onready var _markers: Node2D = get_node_or_null("Markers") as Node2D
@onready var _patch: CharacterBody2D = get_node_or_null("Patch") as CharacterBody2D
@onready var _hud: CanvasLayer = get_node_or_null("HUD") as CanvasLayer

var _respawn_position: Vector2 = Vector2.ZERO
var _pit_death_y: float = 1400.0
var _gate_triggered: bool = false
var _pit_recovering: bool = false
var _spike_recovering: bool = false

var _moving_platforms: Array[Dictionary] = []
var _spike_zones: Array[Area2D] = []
var _bit_scene: PackedScene = null
var _spawned_skill_modules: Dictionary = {}

# --- Sector 4 Boss Encounter State ---
var _boss: Node2D = null
var _arena_barrier: StaticBody2D = null
var _boss_fight_active: bool = false
var _boss_battle_time: float = 0.0
var _victory_triggered: bool = false


func _ready() -> void:
	_resolve_sector_metadata()
	var gs := get_node_or_null("/root/GameState")
	if gs != null and gs.has_method("sync_active_sector"):
		gs.sync_active_sector(sector_number)

	if ResourceLoader.exists(BIT_SCENE_PATH):
		_bit_scene = load(BIT_SCENE_PATH) as PackedScene

	if _patch != null:
		_respawn_position = _patch.global_position

	_compute_pit_threshold()
	_sync_sector_sign_hints()
	_setup_markers()

	if gs != null and gs.has_method("get_active_checkpoint"):
		var saved_cp: Vector2 = gs.get_active_checkpoint(sector_number)
		if saved_cp != Vector2.ZERO and _patch != null:
			_respawn_position = saved_cp
			_patch.global_position = saved_cp
			_patch.velocity = Vector2.ZERO

	_setup_default_skill_modules()
	_setup_hazard_spikes()
	_setup_breakable_crates()
	# Sector 4 starts quieter and ramps up as Patch approaches Lord Glitch's arena
	var start_bgm_db: float = -7.0 if sector_number == 4 else -2.5
	# To swell boss_theme itself on approach instead of sector_4, swap track to "boss_theme"
	# when sector_number == 4 and set restart_if_same to false in _on_boss_activated().
	AudioManager.play_bgm("sector_%d" % clampi(sector_number, 1, 4), 0.7, false, start_bgm_db)


func _physics_process(delta: float) -> void:
	if _boss_fight_active and not _victory_triggered:
		_boss_battle_time += delta
	elif sector_number == 4 and not _victory_triggered:
		_update_boss_approach_bgm()
	_update_moving_platforms(delta)
	_check_spike_overlaps()
	_check_pit_fall()


# ==============================================================================
# 1. SECTOR AUTO-DETECTION, SIGNS & PIT BOUNDS
# ==============================================================================
func _resolve_sector_metadata() -> void:
	if sector_number <= 0:
		if name.begins_with("Level1"):
			sector_number = 1
		elif name.begins_with("Level2"):
			sector_number = 2
		elif name.begins_with("Level3"):
			sector_number = 3
		elif name.begins_with("Level4"):
			sector_number = 4
		else:
			sector_number = 1

	if next_scene_path.is_empty() and SECTOR_SCENES.has(sector_number + 1):
		next_scene_path = str(SECTOR_SCENES[sector_number + 1])


func _compute_pit_threshold() -> void:
	if _terrain != null and _terrain.tile_set != null:
		var used: Rect2i = _terrain.get_used_rect()
		var tile_h: int = _terrain.tile_set.tile_size.y
		_pit_death_y = float(used.end.y * tile_h) + pit_margin_px
	elif _patch != null:
		_pit_death_y = _patch.global_position.y + 520.0


func _sync_sector_sign_hints() -> void:
	if sector_number == 1:
		var hint3 := get_node_or_null("SignHints/Hint_3") as Label
		if hint3 != null and "DEBUG NOVA" in hint3.text:
			hint3.text = "[J] CURSOR SLASH  |  [SHIFT] DASH"


# ==============================================================================
# 2. MARKERS: BITS, CHECKPOINTS, SKILL MODULES, PLATFORMS, GATE, LORD GLITCH
# ==============================================================================
func _setup_markers() -> void:
	if _markers == null:
		return

	var bits_container := Node2D.new()
	bits_container.name = "SpawnedBits"
	add_child(bits_container)

	for child in _markers.get_children():
		if not (child is Marker2D):
			continue
		var marker := child as Marker2D
		var m_name: String = marker.name

		if m_name.begins_with("Bit_"):
			_spawn_level_bit(bits_container, marker.global_position)
		elif m_name.begins_with("Checkpoint_"):
			_build_checkpoint(marker.global_position)
		elif m_name.begins_with("MovingPlatform_"):
			_build_moving_platform(marker.global_position)
		elif m_name == "SkillModule_DataBolt":
			_spawn_skill_module("data_bolt", marker.global_position)
		elif m_name == "SkillModule_DebugNova":
			_spawn_skill_module("debug_nova", marker.global_position)
		elif m_name == "DataGateSpawn":
			_build_data_gate(marker.global_position)
		elif m_name == "LordGlitchSpawn":
			_spawn_lord_glitch(marker.global_position)


func _setup_default_skill_modules() -> void:
	# Auto-place Skill Modules on the opening ledge if not placed via a custom Marker2D
	if sector_number == 2 and not _spawned_skill_modules.has("data_bolt"):
		_spawn_skill_module("data_bolt", Vector2(416.0, 768.0))
	elif sector_number == 3 and not _spawned_skill_modules.has("debug_nova"):
		_spawn_skill_module("debug_nova", Vector2(416.0, 896.0))


func _spawn_skill_module(skill_id: String, floor_pos: Vector2) -> void:
	_spawned_skill_modules[skill_id] = true

	var gs := get_node_or_null("/root/GameState")
	var already_unlocked: bool = false
	if skill_id == "data_bolt":
		already_unlocked = (gs != null and bool(gs.get("unlocked_data_bolt"))) or (_patch != null and bool(_patch.get("has_data_bolt")))
	elif skill_id == "debug_nova":
		already_unlocked = (gs != null and bool(gs.get("unlocked_debug_nova"))) or (_patch != null and bool(_patch.get("has_debug_nova")))

	if already_unlocked:
		return

	var is_ult: bool = skill_id == "debug_nova"
	var accent: Color = Color("#FFC93C") if is_ult else Color("#2EC4B6")
	var core_col: Color = Color("#FFE97D") if is_ult else Color("#7CF5FF")
	var tag_text: String = "ULT MODULE: [L] NOVA" if is_ult else "SKILL MODULE: [K] BOLT"

	var module := Area2D.new()
	module.name = "SkillModule_%s" % skill_id
	module.global_position = floor_pos

	var col := CollisionShape2D.new()
	var rect := RectangleShape2D.new()
	rect.size = Vector2(58.0, 82.0)
	col.shape = rect
	col.position = Vector2(0.0, -40.0)
	module.add_child(col)

	# Pedestal base
	var base := Polygon2D.new()
	base.polygon = PackedVector2Array([
		Vector2(-28, 0), Vector2(28, 0), Vector2(20, -14), Vector2(-20, -14)
	])
	base.color = Color("#1E2538")
	module.add_child(base)

	var trim := Polygon2D.new()
	trim.polygon = PackedVector2Array([
		Vector2(-20, -14), Vector2(20, -14), Vector2(18, -18), Vector2(-18, -18)
	])
	trim.color = accent
	module.add_child(trim)

	# Floating holographic core crystal
	var crystal_holder := Node2D.new()
	crystal_holder.position = Vector2(0.0, -48.0)
	module.add_child(crystal_holder)

	var outer := Polygon2D.new()
	outer.polygon = PackedVector2Array([
		Vector2(0, -22), Vector2(18, 0), Vector2(0, 22), Vector2(-18, 0)
	])
	outer.color = accent
	crystal_holder.add_child(outer)

	var inner := Polygon2D.new()
	inner.polygon = PackedVector2Array([
		Vector2(0, -11), Vector2(9, 0), Vector2(0, 11), Vector2(-9, 0)
	])
	inner.color = core_col
	crystal_holder.add_child(inner)

	var lbl := Label.new()
	lbl.text = tag_text
	lbl.position = Vector2(-82.0, -96.0)
	lbl.modulate = core_col
	lbl.add_theme_font_size_override("font_size", 13)
	module.add_child(lbl)

	var bob := module.create_tween().set_loops()
	bob.tween_property(crystal_holder, "position:y", -56.0, 0.75).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	bob.tween_property(crystal_holder, "position:y", -44.0, 0.75).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)

	var spin := module.create_tween().set_loops()
	spin.tween_property(outer, "scale:x", 0.55, 0.65).set_trans(Tween.TRANS_SINE)
	spin.tween_property(outer, "scale:x", 1.0, 0.65).set_trans(Tween.TRANS_SINE)

	var collected := {"done": false}
	module.body_entered.connect(func(body: Node2D) -> void:
		if collected["done"] or body != _patch or _patch.is_dead:
			return
		collected["done"] = true
		_collect_skill_module(skill_id, module, floor_pos, accent, core_col)
	)
	add_child(module)


func _collect_skill_module(skill_id: String, module: Area2D, floor_pos: Vector2, accent: Color, core_col: Color) -> void:
	AudioManager.play_sfx("skill_unlock", 0.0, 1.0, 0.02)
	var gs := get_node_or_null("/root/GameState")
	if skill_id == "data_bolt":
		if gs != null and gs.has_method("unlock_data_bolt"):
			gs.unlock_data_bolt(_patch)
		elif _patch != null and _patch.has_method("unlock_skill"):
			_patch.unlock_skill("data_bolt")
		if _hud != null and _hud.has_method("show_skill_unlock_banner"):
			_hud.show_skill_unlock_banner(
				"SKILL UNLOCKED // [K] DATA BOLT",
				"Press [K] to fire a long-range binary bolt across gaps and through Glitch Crates.",
				accent
			)
	elif skill_id == "debug_nova":
		if gs != null and gs.has_method("unlock_debug_nova"):
			gs.unlock_debug_nova(_patch)
		elif _patch != null and _patch.has_method("unlock_skill"):
			_patch.unlock_skill("debug_nova")
		if _hud != null and _hud.has_method("show_skill_unlock_banner"):
			_hud.show_skill_unlock_banner(
				"ULTIMATE UNLOCKED // [L] DEBUG NOVA",
				"Press [L] to unleash a wide-range shockwave with brief cast invulnerability.",
				accent
			)

	_spawn_burst(floor_pos + Vector2(0.0, -48.0), accent, core_col, 18)
	_spawn_floating_text(floor_pos + Vector2(-78.0, -104.0), "MODULE INSTALLED!", core_col, 1.35)
	if is_instance_valid(module):
		module.queue_free()


func _spawn_level_bit(container: Node, world_pos: Vector2) -> void:
	if sector_number == 4:
		return
	var bit: Area2D
	if _bit_scene != null:
		bit = _bit_scene.instantiate() as Area2D
	else:
		bit = Area2D.new()
		bit.set_script(load("res://Items/Bit.gd"))
	container.add_child(bit)
	bit.global_position = world_pos


# --- Sector 4 Boss: Lord Glitch Encounter ---
func _spawn_lord_glitch(world_pos: Vector2) -> void:
	var existing := get_node_or_null("LordGlitch") as Node2D
	if existing != null:
		_boss = existing
	elif ResourceLoader.exists(LORD_GLITCH_SCENE_PATH):
		var boss_scene := load(LORD_GLITCH_SCENE_PATH) as PackedScene
		if boss_scene != null:
			_boss = boss_scene.instantiate() as Node2D
			_boss.name = "LordGlitch"
			_boss.global_position = world_pos
			add_child(_boss)

	if _boss == null:
		return

	if _boss.has_signal("boss_activated"):
		_boss.boss_activated.connect(_on_boss_activated)
	if _boss.has_signal("health_changed"):
		_boss.health_changed.connect(_on_boss_health_changed)
	if _boss.has_signal("phase_changed"):
		_boss.phase_changed.connect(_on_boss_phase_changed)
	if _boss.has_signal("defeated"):
		_boss.defeated.connect(_on_boss_defeated)
	if _boss.has_signal("guards_phase_started"):
		_boss.guards_phase_started.connect(_on_boss_guards_phase_started)
	if _boss.has_signal("guards_count_changed"):
		_boss.guards_count_changed.connect(_on_boss_guards_count_changed)
	if _boss.has_signal("guards_cleared"):
		_boss.guards_cleared.connect(_on_boss_guards_cleared)


func _update_boss_approach_bgm() -> void:
	if _boss == null or not is_instance_valid(_boss) or _patch == null or not is_instance_valid(_patch):
		return
	var dist: float = absf(_patch.global_position.x - _boss.global_position.x)
	# Quiet near Elder Root (1550 px), swells quadratically up to -1.0 dB at trigger range (680 px)
	var t: float = clampf(inverse_lerp(1550.0, 680.0, dist), 0.0, 1.0)
	var target_db: float = lerpf(-7.0, -1.0, t * t)
	AudioManager.set_bgm_volume(target_db, 0.0)


func _on_boss_activated(boss_name: String, current_hp: int, max_hp: int) -> void:
	_boss_fight_active = true
	_boss_battle_time = 0.0

	if _patch != null:
		_respawn_position = Vector2(max(_patch.global_position.x, 1280.0), 660.0)

	_raise_arena_barrier()
	AudioManager.play_bgm("boss_theme", 0.25, true, -1.0)

	if _hud != null and _hud.has_method("show_boss_bar"):
		_hud.show_boss_bar(boss_name, current_hp, max_hp)

	if _patch != null:
		_spawn_floating_text(_patch.global_position + Vector2(-115.0, -96.0), "WARNING // BOSS DETECTED", Color("#FF3D6E"), 1.5)


func _on_boss_health_changed(current_hp: int, max_hp: int, phase: int) -> void:
	if _hud != null and _hud.has_method("update_boss_hp"):
		_hud.update_boss_hp(current_hp, max_hp, phase)


func _on_boss_phase_changed(_new_phase: int) -> void:
	AudioManager.set_bgm_pitch(1.10, 0.45)
	AudioManager.set_bgm_volume(0.0, 0.35)
	if _boss != null and is_instance_valid(_boss):
		_spawn_floating_text(_boss.global_position + Vector2(-120.0, -110.0), "PHASE II // OVERCLOCK", Color("#FFC93C"), 1.6)


func _on_boss_guards_phase_started(remaining: int) -> void:
	if _victory_triggered or (_patch != null and _patch.is_dead):
		return
	if _hud != null and _hud.has_method("show_guard_objective"):
		_hud.show_guard_objective(remaining)
	if _hud != null and _hud.has_method("show_elder_guard_alert"):
		_hud.show_elder_guard_alert(remaining)


func _on_boss_guards_count_changed(remaining: int) -> void:
	if _victory_triggered:
		return
	if _hud != null and _hud.has_method("update_guard_objective"):
		_hud.update_guard_objective(remaining)


func _on_boss_guards_cleared() -> void:
	if _hud != null and _hud.has_method("complete_guard_objective"):
		_hud.complete_guard_objective()


func _on_boss_defeated(boss_pos: Vector2) -> void:
	if _victory_triggered:
		return
	_victory_triggered = true
	_boss_fight_active = false
	if _hud != null and _hud.has_method("hide_guard_objective"):
		_hud.hide_guard_objective()

	for proj in get_tree().get_nodes_in_group("boss_projectile"):
		if is_instance_valid(proj):
			proj.queue_free()

	for proj in get_tree().get_nodes_in_group("enemy_projectile"):
		if is_instance_valid(proj):
			proj.queue_free()

	var enemies_node := get_node_or_null("Enemies")
	if enemies_node != null:
		for enemy in enemies_node.get_children():
			if is_instance_valid(enemy):
				_spawn_burst(enemy.global_position, Color("#7CF5FF"), Color("#FFC93C"), 6)
				enemy.queue_free()

	_lower_arena_barrier()
	AudioManager.stop_bgm(0.35)

	_spawn_burst(boss_pos, Color("#FFC93C"), Color("#7CF5FF"), 20)
	_spawn_floating_text(boss_pos + Vector2(-100.0, -96.0), "KERNEL RESTORED!", Color("#FFC93C"), 1.6)

	await get_tree().create_timer(0.8).timeout
	AudioManager.play_bgm("victory", 0.65, true, -2.0)
	_spawn_burst(boss_pos + Vector2(-90.0, -40.0), Color("#7CF5FF"), Color("#2EC4B6"), 14)
	_spawn_burst(boss_pos + Vector2(90.0, -40.0), Color("#FFC93C"), Color("#FF3D6E"), 14)

	await get_tree().create_timer(1.1).timeout

	if _patch != null and is_instance_valid(_patch):
		if _patch.has_method("set_controls_locked"):
			_patch.set_controls_locked(true)
		_collect_remaining_victory_bits(boss_pos)

	var gs := get_node_or_null("/root/GameState")
	if gs != null and gs.has_method("mark_sector_cleared"):
		gs.mark_sector_cleared(sector_number)

	var stats := {
		"battle_time": _boss_battle_time,
		"sectors_cleared": gs.cleared_sectors.size() if gs != null else 4,
		"coins": gs.coins if gs != null else (_patch.coins if _patch != null else 0),
		"hp_level": gs.hp_upgrade_level if gs != null else 0,
		"slash_level": gs.slash_upgrade_level if gs != null else 0,
		"cooldown_level": gs.cooldown_upgrade_level if gs != null else 0,
	}
	if _hud != null and _hud.has_method("show_victory_screen"):
		_hud.show_victory_screen(stats)


func _collect_remaining_victory_bits(boss_pos: Vector2) -> void:
	if _patch == null or not is_instance_valid(_patch):
		return
	for child in get_children():
		if child is Area2D and child.has_method("_collect") and not bool(child.get("_collected")):
			if absf((child as Node2D).global_position.x - boss_pos.x) <= 520.0:
				child.call("_collect", _patch)


func _raise_arena_barrier() -> void:
	if _arena_barrier != null and is_instance_valid(_arena_barrier):
		return
	_arena_barrier = StaticBody2D.new()
	_arena_barrier.name = "ArenaBarrier"
	_arena_barrier.global_position = Vector2(1120.0, 560.0)

	var col := CollisionShape2D.new()
	var rect := RectangleShape2D.new()
	rect.size = Vector2(20.0, 320.0)
	col.shape = rect
	_arena_barrier.add_child(col)

	var beam := Polygon2D.new()
	beam.polygon = PackedVector2Array([
		Vector2(-8, -160), Vector2(8, -160),
		Vector2(8, 160), Vector2(-8, 160)
	])
	beam.color = Color("#FF3D6E", 0.55)
	_arena_barrier.add_child(beam)

	var core := Polygon2D.new()
	core.polygon = PackedVector2Array([
		Vector2(-3, -160), Vector2(3, -160),
		Vector2(3, 160), Vector2(-3, 160)
	])
	core.color = Color("#FFE14D", 0.85)
	_arena_barrier.add_child(core)

	add_child(_arena_barrier)
	var pulse := _arena_barrier.create_tween().set_loops()
	pulse.tween_property(beam, "modulate:a", 0.3, 0.5)
	pulse.tween_property(beam, "modulate:a", 0.85, 0.5)


func _lower_arena_barrier() -> void:
	if _arena_barrier == null or not is_instance_valid(_arena_barrier):
		return
	var b := _arena_barrier
	_arena_barrier = null
	var tw := b.create_tween()
	tw.tween_property(b, "modulate:a", 0.0, 0.4)
	tw.tween_callback(b.queue_free)


# --- Checkpoints (flips existing DecorBG tile from off -> on) ---
func _build_checkpoint(world_pos: Vector2) -> void:
	var zone := Area2D.new()
	zone.name = "CheckpointZone"
	zone.global_position = world_pos + Vector2(0.0, -36.0)

	var col := CollisionShape2D.new()
	var rect := RectangleShape2D.new()
	rect.size = Vector2(56.0, 76.0)
	col.shape = rect
	zone.add_child(col)

	var cp_spawn: Vector2 = world_pos + Vector2(0.0, -44.0)
	var gs := get_node_or_null("/root/GameState")
	var saved_cp: Vector2 = gs.get_active_checkpoint(sector_number) if (gs != null and gs.has_method("get_active_checkpoint")) else Vector2.ZERO
	var already_active: bool = saved_cp != Vector2.ZERO and saved_cp.distance_to(cp_spawn) < 2.0

	# Pulsing orb halo so unlit save points stand out clearly
	var halo := Polygon2D.new()
	halo.position = Vector2(0.0, -8.0)
	halo.polygon = PackedVector2Array([
		Vector2(0, -18), Vector2(13, -13), Vector2(18, 0), Vector2(13, 13),
		Vector2(0, 18), Vector2(-13, 13), Vector2(-18, 0), Vector2(-13, -13)
	])
	halo.color = Color("#7CF5FF", 0.36) if already_active else Color("#FFC93C", 0.34)
	zone.add_child(halo)

	var halo_tw := zone.create_tween().set_loops()
	halo_tw.tween_property(halo, "scale", Vector2(1.22, 1.22), 0.75).set_trans(Tween.TRANS_SINE)
	halo_tw.parallel().tween_property(halo, "modulate:a", 0.95, 0.75)
	halo_tw.tween_property(halo, "scale", Vector2(0.92, 0.92), 0.75).set_trans(Tween.TRANS_SINE)
	halo_tw.parallel().tween_property(halo, "modulate:a", 0.45, 0.75)

	# Small bobbing diamond pointer above the post until activated
	var pointer := Polygon2D.new()
	pointer.position = Vector2(0.0, -36.0)
	pointer.polygon = PackedVector2Array([
		Vector2(0, 7), Vector2(6, -1), Vector2(0, -6), Vector2(-6, -1)
	])
	pointer.color = Color("#FFC93C", 0.95)
	pointer.visible = not already_active
	zone.add_child(pointer)

	if already_active:
		_flip_checkpoint_tile(world_pos)
	else:
		var ptr_tw := zone.create_tween().set_loops()
		ptr_tw.tween_property(pointer, "position:y", -43.0, 0.55).set_trans(Tween.TRANS_SINE)
		ptr_tw.tween_property(pointer, "position:y", -34.0, 0.55).set_trans(Tween.TRANS_SINE)

	var activated := {"done": already_active}
	zone.body_entered.connect(func(body: Node2D) -> void:
		if activated["done"] or body != _patch or _patch.is_dead:
			return
		activated["done"] = true
		halo.color = Color("#7CF5FF", 0.36)
		pointer.visible = false
		_activate_checkpoint(world_pos)
	)
	add_child(zone)


func _flip_checkpoint_tile(world_pos: Vector2) -> void:
	if _decor_bg == null:
		return
	var local_above: Vector2 = _decor_bg.to_local(world_pos + Vector2(0.0, -32.0))
	var cell: Vector2i = _decor_bg.local_to_map(local_above)
	var src_id: int = _decor_bg.get_cell_source_id(cell)
	if src_id != -1 and _decor_bg.get_cell_atlas_coords(cell) == TILE_CHECKPOINT_OFF:
		_decor_bg.set_cell(cell, src_id, TILE_CHECKPOINT_ON)


func _activate_checkpoint(world_pos: Vector2) -> void:
	AudioManager.play_sfx("checkpoint", -1.0, 1.0, 0.02)
	_respawn_position = world_pos + Vector2(0.0, -44.0)

	var gs := get_node_or_null("/root/GameState")
	if gs != null and gs.has_method("set_active_checkpoint"):
		gs.set_active_checkpoint(sector_number, _respawn_position)

	_flip_checkpoint_tile(world_pos)

	if _patch != null and _patch.has_method("heal"):
		_patch.heal(1)

	_spawn_burst(world_pos + Vector2(0.0, -44.0), Color("#2EC4B6"), Color("#7CF5FF"), 8)
	_spawn_floating_text(world_pos + Vector2(-72.0, -92.0), "CHECKPOINT SAVED", Color("#7CF5FF"), 1.2)


# --- Moving Platform (auto-measures Terrain gap walls for exact travel bounds) ---
func _build_moving_platform(world_pos: Vector2) -> void:
	var plat_width: float = 128.0
	var half_w: float = plat_width * 0.5
	var left_bound: float = world_pos.x - 64.0
	var right_bound: float = world_pos.x + 64.0

	if _terrain != null and _terrain.tile_set != null:
		var tile_w: int = _terrain.tile_set.tile_size.x
		var cell: Vector2i = _terrain.local_to_map(_terrain.to_local(world_pos))
		var left_wall: int = cell.x
		var right_wall: int = cell.x

		for step in range(1, 16):
			if _terrain.get_cell_source_id(Vector2i(cell.x - step, cell.y)) != -1:
				left_wall = cell.x - step
				break
		for step in range(1, 16):
			if _terrain.get_cell_source_id(Vector2i(cell.x + step, cell.y)) != -1:
				right_wall = cell.x + step
				break

		if left_wall < cell.x and right_wall > cell.x:
			var gap_left_px: float = float((left_wall + 1) * tile_w)
			var gap_right_px: float = float(right_wall * tile_w)
			if gap_right_px - gap_left_px > plat_width + 16.0:
				left_bound = gap_left_px + half_w + 4.0
				right_bound = gap_right_px - half_w - 4.0

	var body := AnimatableBody2D.new()
	body.name = "MovingPlatform"
	body.sync_to_physics = true
	body.global_position = Vector2((left_bound + right_bound) * 0.5, world_pos.y + 8.0)

	var col := CollisionShape2D.new()
	var rect := RectangleShape2D.new()
	rect.size = Vector2(plat_width, 16.0)
	col.shape = rect
	col.one_way_collision = true
	body.add_child(col)

	if ResourceLoader.exists(TILES_SVG_PATH):
		var tiles_tex: Texture2D = load(TILES_SVG_PATH) as Texture2D
		for offset_x in [-32.0, 32.0]:
			var sp := Sprite2D.new()
			sp.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
			var atlas := AtlasTexture.new()
			atlas.atlas = tiles_tex
			atlas.region = Rect2(128, 256, 64, 64) # prop_oneway_bridge
			sp.texture = atlas
			sp.position = Vector2(offset_x, 20.0)
			body.add_child(sp)
	else:
		var bar := Polygon2D.new()
		bar.polygon = PackedVector2Array([
			Vector2(-half_w, -8), Vector2(half_w, -8),
			Vector2(half_w, 8), Vector2(-half_w, 8)
		])
		bar.color = Color("#7CF5FF")
		body.add_child(bar)

	add_child(body)
	_moving_platforms.append({
		"node": body,
		"left_x": left_bound,
		"right_x": right_bound,
		"dir": 1,
		"speed": 110.0,
		"wait": 0.25,
		"pause_time": 0.45,
	})


func _update_moving_platforms(delta: float) -> void:
	for p in _moving_platforms:
		var node: AnimatableBody2D = p["node"]
		if not is_instance_valid(node):
			continue
		var wait: float = float(p["wait"])
		if wait > 0.0:
			p["wait"] = wait - delta
			continue

		var dir: int = int(p["dir"])
		var target_x: float = float(p["right_x"]) if dir > 0 else float(p["left_x"])
		node.position.x = move_toward(node.position.x, target_x, float(p["speed"]) * delta)

		if is_equal_approx(node.position.x, target_x):
			p["dir"] = -dir
			p["wait"] = float(p["pause_time"])


# --- Data Gate (Level Clear & Next Sector Portal) ---
func _build_data_gate(world_pos: Vector2) -> void:
	var gate := Area2D.new()
	gate.name = "DataGate"
	gate.global_position = world_pos + Vector2(0.0, -64.0)

	var col := CollisionShape2D.new()
	var rect := RectangleShape2D.new()
	rect.size = Vector2(72.0, 124.0)
	col.shape = rect
	gate.add_child(col)

	var frame := Polygon2D.new()
	frame.polygon = PackedVector2Array([
		Vector2(-40, 64), Vector2(-40, -54), Vector2(-28, -66),
		Vector2(28, -66), Vector2(40, -54), Vector2(40, 64),
		Vector2(28, 64), Vector2(28, -48), Vector2(20, -56),
		Vector2(-20, -56), Vector2(-28, -48), Vector2(-28, 64)
	])
	frame.color = Color("#1E2538")
	gate.add_child(frame)

	var field := Polygon2D.new()
	field.polygon = PackedVector2Array([
		Vector2(-26, 62), Vector2(-26, -46), Vector2(-18, -54),
		Vector2(18, -54), Vector2(26, -46), Vector2(26, 62)
	])
	field.color = Color("#2EC4B6", 0.42)
	gate.add_child(field)

	var core := Polygon2D.new()
	core.polygon = PackedVector2Array([
		Vector2(-12, 54), Vector2(-12, -38), Vector2(12, -38), Vector2(12, 54)
	])
	core.color = Color("#7CF5FF", 0.65)
	gate.add_child(core)

	var pulse_tw := gate.create_tween().set_loops()
	pulse_tw.tween_property(core, "modulate:a", 0.35, 0.75).set_trans(Tween.TRANS_SINE)
	pulse_tw.tween_property(core, "modulate:a", 1.0, 0.75).set_trans(Tween.TRANS_SINE)

	var lbl := Label.new()
	lbl.text = "DATA GATE"
	lbl.position = Vector2(-44.0, -94.0)
	lbl.modulate = Color("#FFC93C")
	lbl.add_theme_font_size_override("font_size", 14)
	gate.add_child(lbl)

	gate.body_entered.connect(_on_data_gate_entered)
	add_child(gate)


func _on_data_gate_entered(body: Node2D) -> void:
	if _gate_triggered or body != _patch or _patch.is_dead:
		return
	_gate_triggered = true
	AudioManager.play_sfx("data_gate", 0.0, 1.0, 0.02)

	if _patch.has_method("set_controls_locked"):
		_patch.set_controls_locked(true)

	var gs := get_node_or_null("/root/GameState")
	if gs != null and gs.has_method("mark_sector_cleared"):
		gs.mark_sector_cleared(sector_number)

	_spawn_burst(_patch.global_position, Color("#7CF5FF"), Color("#FFC93C"), 14)
	_spawn_floating_text(_patch.global_position + Vector2(-95.0, -88.0), "SECTOR 0%d RESTORED!" % sector_number, Color("#FFC93C"), 1.3)

	await get_tree().create_timer(0.65).timeout

	var dest: String = next_scene_path if not next_scene_path.is_empty() else "res://UI/MainMenu.tscn"
	if gs != null and gs.has_method("transition_to_scene"):
		gs.transition_to_scene(dest, 0, true)
	else:
		get_tree().change_scene_to_file(dest)


# ==============================================================================
# 3. SPIKE HAZARDS & BOTTOMLESS PITS
# ==============================================================================
func _setup_hazard_spikes() -> void:
	if _hazards == null:
		return

	var container := Node2D.new()
	container.name = "HazardTriggers"
	add_child(container)

	for cell in _hazards.get_used_cells():
		var atlas: Vector2i = _hazards.get_cell_atlas_coords(cell)
		if atlas != TILE_SPIKES_UP and atlas != TILE_SPIKES_DOWN:
			continue

		var center_world: Vector2 = _hazards.to_global(_hazards.map_to_local(cell))
		var offset_y: float = 14.0 if atlas == TILE_SPIKES_UP else -14.0

		var zone := Area2D.new()
		zone.global_position = center_world + Vector2(0.0, offset_y)
		zone.set_meta("is_ceiling", atlas == TILE_SPIKES_DOWN)

		var col := CollisionShape2D.new()
		var rect := RectangleShape2D.new()
		rect.size = Vector2(50.0, 36.0)
		col.shape = rect
		zone.add_child(col)

		zone.body_entered.connect(func(body: Node2D) -> void:
			if body == _patch:
				_damage_patch_from_spike(zone)
		)
		container.add_child(zone)
		_spike_zones.append(zone)


func _check_spike_overlaps() -> void:
	if _patch == null or _patch.is_dead or _gate_triggered or _victory_triggered or _spike_recovering:
		return
	for zone in _spike_zones:
		if not is_instance_valid(zone) or not zone.overlaps_body(_patch):
			continue
		var is_ceiling: bool = bool(zone.get_meta("is_ceiling", false))
		if is_ceiling and _patch.invuln_timer > 0.0:
			continue
		_damage_patch_from_spike(zone)
		return


func _damage_patch_from_spike(zone: Area2D) -> void:
	if _patch == null or _patch.is_dead or _gate_triggered or _victory_triggered or _spike_recovering:
		return

	var is_ceiling: bool = bool(zone.get_meta("is_ceiling", false))
	if is_ceiling:
		if _patch.invuln_timer > 0.0:
			return
		var kb_dir: int = -1 if _patch.global_position.x < zone.global_position.x else 1
		_patch.take_damage(1, kb_dir)
		if not _patch.is_dead:
			_patch.velocity.y = 200.0
		return

	_spike_recovering = true
	var hit_pos: Vector2 = _patch.global_position
	if _patch.invuln_timer <= 0.0:
		_patch.take_damage(1, 0)

	if _patch.is_dead:
		_spike_recovering = false
		return

	_spawn_burst(hit_pos, Color("#FF3D6E"), Color("#FFC93C"), 8)
	_patch.velocity = Vector2.ZERO
	if _patch.has_method("set_controls_locked"):
		_patch.set_controls_locked(true)

	await get_tree().create_timer(0.18).timeout

	if not is_instance_valid(self) or not is_inside_tree():
		return
	if _patch == null or not is_instance_valid(_patch) or _patch.is_dead:
		_spike_recovering = false
		return

	if _patch.has_method("set_controls_locked"):
		_patch.set_controls_locked(false)
	if _respawn_position != Vector2.ZERO and _patch.has_method("respawn_at"):
		_patch.respawn_at(_respawn_position)
		_spawn_burst(_respawn_position, Color("#7CF5FF"), Color("#2EC4B6"), 8)

	_spike_recovering = false


func _check_pit_fall() -> void:
	if _patch == null or _patch.is_dead or _gate_triggered or _pit_recovering or _victory_triggered:
		return
	if _patch.global_position.y <= _pit_death_y:
		return

	_pit_recovering = true
	if _patch.invuln_timer <= 0.0:
		_patch.take_damage(1, 0)

	if not _patch.is_dead and _respawn_position != Vector2.ZERO and _patch.has_method("respawn_at"):
		_patch.respawn_at(_respawn_position)
		_spawn_burst(_respawn_position, Color("#7CF5FF"), Color("#FF3D6E"), 8)

	_pit_recovering = false


# ==============================================================================
# 4. BREAKABLE GLITCH CRATES (Terrain Atlas 8,4)
# ==============================================================================
func _setup_breakable_crates() -> void:
	if _terrain == null:
		return

	var container := Node2D.new()
	container.name = "GlitchCrates"
	add_child(container)

	for cell in _terrain.get_used_cells():
		if _terrain.get_cell_atlas_coords(cell) != TILE_GLITCH_CRATE:
			continue

		var world_center: Vector2 = _terrain.to_global(_terrain.map_to_local(cell))
		var hurtbox := Area2D.new()
		hurtbox.add_to_group("breakable_crate")
		hurtbox.global_position = world_center

		var col := CollisionShape2D.new()
		var rect := RectangleShape2D.new()
		rect.size = Vector2(72.0, 72.0)
		col.shape = rect
		hurtbox.add_child(col)

		var broken := {"done": false}
		hurtbox.area_entered.connect(func(area: Area2D) -> void:
			if broken["done"] or not area.is_in_group("player_attack"):
				return
			broken["done"] = true
			_break_glitch_crate(cell, world_center, hurtbox)
		)
		container.add_child(hurtbox)


func _break_glitch_crate(cell: Vector2i, world_center: Vector2, hurtbox: Area2D) -> void:
	AudioManager.play_sfx("crate_break", -1.5)
	if _terrain != null:
		_terrain.erase_cell(cell)
	if is_instance_valid(hurtbox):
		hurtbox.queue_free()

	_spawn_burst(world_center, Color("#FF3D6E"), Color("#FFC93C"), 10)

	if sector_number != 4:
		for i in 2:
			var spread: float = (-24.0 if i == 0 else 24.0) + randf_range(-6.0, 6.0)
			call_deferred("_spawn_crate_bit", world_center, spread)


func _spawn_crate_bit(origin: Vector2, spread: float) -> void:
	if sector_number == 4:
		return
	var bit: Area2D
	if _bit_scene != null:
		bit = _bit_scene.instantiate() as Area2D
	else:
		bit = Area2D.new()
		bit.set_script(load("res://Items/Bit.gd"))
	add_child(bit)
	bit.global_position = origin
	if bit.has_method("launch_drop"):
		bit.launch_drop(spread)


# ==============================================================================
# 5. SHARED FEEDBACK FX
# ==============================================================================
func _spawn_burst(pos: Vector2, col_a: Color, col_b: Color, count: int) -> void:
	for i in count:
		var ang: float = TAU * float(i) / float(max(count, 1)) + randf_range(-0.2, 0.2)
		var shard := Polygon2D.new()
		var half: float = randf_range(3.0, 5.5)
		shard.polygon = PackedVector2Array([
			Vector2(-half, -half), Vector2(half, -half),
			Vector2(half, half), Vector2(-half, half)
		])
		shard.color = col_a if i % 2 == 0 else col_b
		shard.global_position = pos
		add_child(shard)

		var drift := Vector2(cos(ang), sin(ang)) * randf_range(32.0, 68.0)
		var tw := shard.create_tween().set_parallel(true)
		tw.tween_property(shard, "global_position", pos + drift, 0.34)
		tw.tween_property(shard, "scale", Vector2.ZERO, 0.34)
		tw.chain().tween_callback(shard.queue_free)


func _spawn_floating_text(pos: Vector2, text: String, tint: Color, duration: float = 1.0) -> void:
	var lbl := Label.new()
	lbl.text = text
	lbl.global_position = pos
	lbl.modulate = tint
	lbl.add_theme_font_size_override("font_size", 16)
	add_child(lbl)

	var tw := lbl.create_tween().set_parallel(true)
	tw.tween_property(lbl, "global_position:y", pos.y - 36.0, duration)
	tw.tween_property(lbl, "modulate:a", 0.0, duration).set_delay(duration * 0.3)
	tw.chain().tween_callback(lbl.queue_free)
