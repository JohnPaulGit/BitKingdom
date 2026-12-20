extends CharacterBody2D

signal defeated(enemy_name: String, world_pos: Vector2)
signal loot_dropped(amount: int, world_pos: Vector2)

const BIT_SCENE_PATH: String = "res://Items/Bit.tscn"
const BIT_SCRIPT_PATH: String = "res://Items/Bit.gd"
const HEALTH_SCENE_PATH: String = "res://Items/HealthPickup.tscn"
const HEALTH_SCRIPT_PATH: String = "res://Items/HealthPickup.gd"

# ==============================================================================
# 1. TUNABLE SETTINGS (Edit here OR in Godot's Inspector panel)
# ==============================================================================
@export_group("Patrol Movement")
@export var patrol_speed: float = 95.0
@export var patrol_distance: float = 160.0

@export_group("Attack AI")
@export var aggro_range: float = 270.0
@export var aggro_vertical_tolerance: float = 100.0
@export var telegraph_time: float = 0.38
@export var lunge_speed: float = 290.0
@export var lunge_jump_velocity: float = -210.0
@export var lunge_duration: float = 0.46
@export var recover_time: float = 0.52
@export var attack_cooldown: float = 1.35

@export_group("Combat & Drops")
@export var enemy_name: String = "Glitch Bug"
@export var max_hp: int = 6
@export var attack_damage: int = 1
@export var knockback_force: float = 240.0
@export var bits_dropped: int = 2
@export var drop_health_on_death: bool = true
@export var health_drop_shards: int = 1 # 1 = 1/8 HP bar (8 bugs = +1 HP)
@export var health_drop_full_hp: int = 0 # If > 0, dropped pickup heals this many full HP bars


# ==============================================================================
# 2. NODE REFERENCES & LIVE STATE
# ==============================================================================
enum State {
	PATROL,
	TELEGRAPH,
	LUNGE,
	RECOVER
}

@onready var sprite: AnimatedSprite2D = $AnimatedSprite2D
@onready var hurtbox: Area2D = $Hurtbox
@onready var damage_zone: Area2D = $DamageZone
@onready var wall_ray: RayCast2D = $WallRay
@onready var floor_ray: RayCast2D = $FloorRay

var gravity: float = ProjectSettings.get_setting("physics/2d/default_gravity")
var hp: int = max_hp
var is_dead: bool = false
var direction: int = -1 # -1 = left, 1 = right
var start_x: float = 0.0
var hurt_timer: float = 0.0

var _state: State = State.PATROL
var _state_timer: float = 0.0
var _attack_cd: float = 0.0
var _spark_timer: float = 0.0
var _patch: CharacterBody2D = null
var _patch_ignored: bool = false
var _base_scale: Vector2 = Vector2(0.25, 0.25)


# ==============================================================================
# 3. BUILT-IN GODOT LOOP
# ==============================================================================
func _ready() -> void:
	add_to_group("enemy")
	collision_layer = 4 # Layer 3: Enemies pass through Patch and each other
	collision_mask = 1  # Collide with World / Terrain

	hp = max_hp
	start_x = global_position.x
	_base_scale = sprite.scale
	sprite.play(&"Patrol")

	hurtbox.add_to_group("enemy_hurtbox")
	if not hurtbox.area_entered.is_connected(_on_hurtbox_area_entered):
		hurtbox.area_entered.connect(_on_hurtbox_area_entered)
	if not damage_zone.body_entered.is_connected(_on_damage_zone_body_entered):
		damage_zone.body_entered.connect(_on_damage_zone_body_entered)

	_update_facing()
	_ensure_patch_ref()


func _physics_process(delta: float) -> void:
	if is_dead:
		return

	hurt_timer = max(hurt_timer - delta, 0.0)
	_attack_cd = max(_attack_cd - delta, 0.0)
	_ensure_patch_ref()

	if not is_on_floor():
		velocity.y += gravity * delta

	if hurt_timer > 0.0:
		velocity.x = move_toward(velocity.x, 0.0, 900.0 * delta)
	else:
		_process_ai(delta)

	move_and_slide()
	_check_damage_overlap()
	_animate_bug()


# ==============================================================================
# 4. ATTACK & PATROL STATE MACHINE
# ==============================================================================
func _process_ai(delta: float) -> void:
	match _state:
		State.PATROL:
			velocity.x = direction * patrol_speed
			_check_turn_around()
			if _can_aggro_patch():
				_enter_state(State.TELEGRAPH)

		State.TELEGRAPH:
			_state_timer -= delta
			velocity.x = move_toward(velocity.x, 0.0, 900.0 * delta)
			_face_patch()
			if _state_timer <= 0.0:
				_enter_state(State.LUNGE)

		State.LUNGE:
			_state_timer -= delta
			_spark_timer -= delta
			if _spark_timer <= 0.0:
				_spark_timer = 0.08
				_spawn_lunge_spark()

			var hit_wall: bool = is_on_wall() or wall_ray.is_colliding()
			var at_ledge: bool = is_on_floor() and not floor_ray.is_colliding()
			if hit_wall or at_ledge or _state_timer <= 0.0:
				velocity.x *= 0.25
				_enter_state(State.RECOVER)

		State.RECOVER:
			_state_timer -= delta
			velocity.x = move_toward(velocity.x, 0.0, 850.0 * delta)
			if _state_timer <= 0.0:
				_enter_state(State.PATROL)


func _enter_state(new_state: State) -> void:
	_state = new_state

	match new_state:
		State.PATROL:
			sprite.scale = _base_scale
			sprite.speed_scale = 1.0
			sprite.modulate = Color.WHITE

		State.TELEGRAPH:
			_state_timer = telegraph_time
			_face_patch()
			sprite.scale = _base_scale * Vector2(1.14, 0.84)
			sprite.speed_scale = 0.5
			sprite.modulate = Color(1.45, 0.85, 0.95, 1.0)
			_spawn_alert_callout()
			AudioManager.play_sfx("bug_alert", -2.5)

		State.LUNGE:
			_state_timer = lunge_duration
			AudioManager.play_sfx("bug_lunge", -2.0)
			_spark_timer = 0.0
			_face_patch()
			velocity.x = direction * lunge_speed
			if is_on_floor():
				velocity.y = lunge_jump_velocity
			sprite.scale = _base_scale * Vector2(1.1, 0.92)
			sprite.speed_scale = 2.0
			sprite.modulate = Color(1.35, 0.72, 0.88, 1.0)

		State.RECOVER:
			_state_timer = recover_time
			_attack_cd = attack_cooldown
			sprite.scale = _base_scale
			sprite.speed_scale = 0.8
			sprite.modulate = Color.WHITE


func _is_attack_active() -> bool:
	return not is_dead and _state == State.LUNGE and hurt_timer <= 0.0


func _can_aggro_patch() -> bool:
	if _attack_cd > 0.0 or _patch == null or not is_instance_valid(_patch):
		return false
	if _patch.is_dead or _patch.is_dropping_in or _patch.controls_locked:
		return false

	var dx: float = _patch.global_position.x - global_position.x
	var dy: float = abs(_patch.global_position.y - global_position.y)
	if abs(dx) > aggro_range or dy > aggro_vertical_tolerance:
		return false

	# Don't lunge straight into a wall or off a ledge
	var toward_dir: int = 1 if dx >= 0.0 else -1
	if toward_dir == direction and (wall_ray.is_colliding() or (is_on_floor() and not floor_ray.is_colliding())):
		return false

	return true


func _ensure_patch_ref() -> void:
	if _patch != null and is_instance_valid(_patch):
		if not _patch_ignored:
			_ignore_patch_collision()
		return
	_patch_ignored = false
	var players := get_tree().get_nodes_in_group("player")
	if not players.is_empty() and players[0] is CharacterBody2D:
		_patch = players[0] as CharacterBody2D
		_ignore_patch_collision()


func _ignore_patch_collision() -> void:
	if _patch == null or not is_instance_valid(_patch):
		return
	add_collision_exception_with(_patch)
	_patch.add_collision_exception_with(self)
	if wall_ray != null:
		wall_ray.add_exception(_patch)
	if floor_ray != null:
		floor_ray.add_exception(_patch)
	_patch_ignored = true


func _face_patch() -> void:
	if _patch == null or not is_instance_valid(_patch):
		return
	var dx: float = _patch.global_position.x - global_position.x
	if abs(dx) > 8.0:
		direction = 1 if dx > 0.0 else -1
		_update_facing()


func _check_turn_around() -> void:
	var hit_wall: bool = is_on_wall() or wall_ray.is_colliding()
	var at_ledge: bool = is_on_floor() and not floor_ray.is_colliding()
	var too_far: bool = abs(global_position.x - start_x) >= patrol_distance and sign(global_position.x - start_x) == direction

	if hit_wall or at_ledge or too_far:
		direction *= -1
		_update_facing()


func _update_facing() -> void:
	sprite.flip_h = direction < 0
	wall_ray.target_position = Vector2(28.0 * direction, 0.0)
	floor_ray.position = Vector2(22.0 * direction, 0.0)


func _animate_bug() -> void:
	if hurt_timer > 0.0:
		sprite.scale = _base_scale
		sprite.speed_scale = 1.0
		if sprite.animation != &"Hit":
			sprite.play(&"Hit")
	elif sprite.animation != &"Patrol":
		sprite.play(&"Patrol")


# ==============================================================================
# 5. DAMAGE, DEATH, OVERLAP & DROPS
# ==============================================================================
func _on_hurtbox_area_entered(area: Area2D) -> void:
	if is_dead or not area.is_in_group("player_attack") or hurt_timer > 0.0:
		return

	var dmg: int = int(area.get_meta("damage", 1))
	var is_crit: bool = bool(area.get_meta("is_crit", false))
	var kb_dir: int = int(area.get_meta("knockback_dir", 1))

	hp -= dmg
	hurt_timer = 0.24
	velocity.x = kb_dir * knockback_force
	velocity.y = -140.0

	# Interrupt telegraph or lunge when struck
	if _state == State.TELEGRAPH or _state == State.LUNGE:
		_enter_state(State.RECOVER)
	sprite.modulate = Color.WHITE

	_spawn_damage_number(dmg, is_crit)

	if hp <= 0:
		_die()
	else:
		AudioManager.play_sfx("enemy_hit", -2.0)


func _die() -> void:
	if is_dead:
		return
	is_dead = true
	AudioManager.play_sfx("enemy_die", -1.0)
	if hurtbox != null:
		hurtbox.set_deferred("monitoring", false)
		hurtbox.set_deferred("monitorable", false)
	if damage_zone != null:
		damage_zone.set_deferred("monitoring", false)
		damage_zone.set_deferred("monitorable", false)

	var death_pos: Vector2 = global_position
	var dropped: int = _drop_bits()
	_drop_health()
	loot_dropped.emit(dropped, death_pos)
	defeated.emit(enemy_name, death_pos)
	queue_free()


func _on_damage_zone_body_entered(body: Node2D) -> void:
	if not _is_attack_active():
		return
	if body.is_in_group("player") and body.has_method("take_damage"):
		var kb_dir: int = -1 if body.global_position.x < global_position.x else 1
		body.take_damage(attack_damage, kb_dir)


func _check_damage_overlap() -> void:
	if not _is_attack_active() or _patch == null or not is_instance_valid(_patch):
		return
	if _patch.is_dead or _patch.invuln_timer > 0.0:
		return
	if damage_zone.overlaps_body(_patch):
		var kb_dir: int = -1 if _patch.global_position.x < global_position.x else 1
		_patch.take_damage(attack_damage, kb_dir)


# ==============================================================================
# 6. FX & DROPS
# ==============================================================================
func _spawn_alert_callout() -> void:
	var parent_node := get_parent()
	if parent_node == null:
		return
	var lbl := Label.new()
	lbl.text = "!"
	lbl.global_position = global_position + Vector2(-4.0, -56.0)
	lbl.modulate = Color("#FFE14D")
	lbl.add_theme_font_size_override("font_size", 18)
	parent_node.add_child(lbl)

	var tw := lbl.create_tween().set_parallel(true)
	tw.tween_property(lbl, "global_position:y", lbl.global_position.y - 18.0, 0.34)
	tw.tween_property(lbl, "modulate:a", 0.0, 0.34).set_delay(0.14)
	tw.chain().tween_callback(lbl.queue_free)


func _spawn_lunge_spark() -> void:
	var parent_node := get_parent()
	if parent_node == null:
		return
	var spark := Polygon2D.new()
	spark.polygon = PackedVector2Array([
		Vector2(-3.5, -3.5), Vector2(3.5, -3.5),
		Vector2(3.5, 3.5), Vector2(-3.5, 3.5)
	])
	spark.color = Color("#FF3D6E")
	spark.global_position = global_position + Vector2(-direction * 14.0, randf_range(-10.0, 6.0))
	parent_node.add_child(spark)

	var tw := spark.create_tween().set_parallel(true)
	tw.tween_property(spark, "global_position:x", spark.global_position.x - direction * 22.0, 0.22)
	tw.tween_property(spark, "scale", Vector2.ZERO, 0.22)
	tw.chain().tween_callback(spark.queue_free)


func _spawn_damage_number(dmg: int, is_crit: bool) -> void:
	var parent_node := get_parent()
	if parent_node == null:
		return
	var lbl := Label.new()
	lbl.text = "-%d!" % dmg if is_crit else "-%d" % dmg
	lbl.global_position = global_position + Vector2(randf_range(-10.0, 10.0), -42.0)
	lbl.modulate = Color("#FFC93C") if is_crit else Color("#7CF5FF")
	lbl.add_theme_font_size_override("font_size", 16 if is_crit else 14)
	parent_node.add_child(lbl)

	var tw := lbl.create_tween().set_parallel(true)
	tw.tween_property(lbl, "global_position:y", lbl.global_position.y - 26.0, 0.45)
	tw.tween_property(lbl, "modulate:a", 0.0, 0.45).set_delay(0.12)
	tw.chain().tween_callback(lbl.queue_free)


func _drop_bits() -> int:
	var parent_node: Node = get_parent()
	if parent_node == null or bits_dropped <= 0:
		return 0

	var bit_scene: PackedScene = load(BIT_SCENE_PATH) as PackedScene if ResourceLoader.exists(BIT_SCENE_PATH) else null
	var bit_script: Script = load(BIT_SCRIPT_PATH) as Script if (bit_scene == null and ResourceLoader.exists(BIT_SCRIPT_PATH)) else null
	if bit_scene == null and bit_script == null:
		push_warning("GlitchBug: Neither %s nor %s could be found." % [BIT_SCENE_PATH, BIT_SCRIPT_PATH])
		return 0

	var origin: Vector2 = global_position + Vector2(0.0, -10.0)
	var spawned_count: int = 0

	for i in bits_dropped:
		var spread: float = (float(i) - float(bits_dropped - 1) * 0.5) * 28.0 + randf_range(-8.0, 8.0)
		if _spawn_dropped_bit(parent_node, bit_scene, bit_script, origin, spread):
			spawned_count += 1

	return spawned_count


func _spawn_dropped_bit(
	parent_node: Node,
	bit_scene: PackedScene,
	bit_script: Script,
	origin: Vector2,
	spread: float
) -> bool:
	if not is_instance_valid(parent_node):
		return false

	var bit: Area2D = null
	if bit_scene != null:
		bit = bit_scene.instantiate() as Area2D
	elif bit_script != null:
		bit = Area2D.new()
		bit.set_script(bit_script)

	if bit == null:
		return false

	if parent_node is Node2D:
		bit.position = (parent_node as Node2D).to_local(origin)
	else:
		bit.position = origin

	parent_node.call_deferred("add_child", bit)
	if bit.has_method("launch_drop"):
		bit.call_deferred("launch_drop", spread)
	return true


func _drop_health() -> bool:
	var parent_node: Node = get_parent()
	if parent_node == null or not drop_health_on_death or (health_drop_shards <= 0 and health_drop_full_hp <= 0):
		return false

	var health_scene: PackedScene = load(HEALTH_SCENE_PATH) as PackedScene if ResourceLoader.exists(HEALTH_SCENE_PATH) else null
	var health_script: Script = load(HEALTH_SCRIPT_PATH) as Script if (health_scene == null and ResourceLoader.exists(HEALTH_SCRIPT_PATH)) else null
	if health_scene == null and health_script == null:
		push_warning("GlitchBug: Neither %s nor %s could be found. Add res://Items/HealthPickup.gd to enable health drops." % [HEALTH_SCENE_PATH, HEALTH_SCRIPT_PATH])
		return false

	var pickup: Area2D = null
	if health_scene != null:
		pickup = health_scene.instantiate() as Area2D
	elif health_script != null:
		pickup = Area2D.new()
		pickup.set_script(health_script)

	if pickup == null:
		return false

	pickup.set("shard_value", health_drop_shards)
	pickup.set("full_hp_value", health_drop_full_hp)

	var origin: Vector2 = global_position + Vector2(0.0, -14.0)
	if parent_node is Node2D:
		pickup.position = (parent_node as Node2D).to_local(origin)
	else:
		pickup.position = origin

	parent_node.call_deferred("add_child", pickup)
	if pickup.has_method("launch_drop"):
		pickup.call_deferred("launch_drop", 0.0)
	return true
