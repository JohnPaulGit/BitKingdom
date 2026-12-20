extends CharacterBody2D

# ==============================================================================
# 1. SIGNALS
# ==============================================================================
signal boss_activated(boss_name: String, current_hp: int, max_hp: int)
signal health_changed(current_hp: int, max_hp: int, phase: int)
signal phase_changed(new_phase: int)
signal defeated(boss_position: Vector2)
signal guards_phase_started(remaining_guards: int)
signal guards_count_changed(remaining_guards: int)
signal guards_cleared


# ==============================================================================
# 2. TUNABLE SETTINGS
# ==============================================================================
const BIT_SCENE_PATH: String = "res://Items/Bit.tscn"
const BUG_SCENE_PATH: String = "res://Enemy/GlitchBug.tscn"
const DRONE_SCENE_PATH: String = "res://Enemy/NullDrone.tscn"
const GLITCH_TOKENS: Array[String] = ["ERR", "0xFF", "NULL", "NaN", "SEG", "404"]

@export_group("Identity & Arena")
@export var boss_name: String = "LORD GLITCH // KERNEL OVERLORD"
@export var activation_range: float = 680.0
@export var arena_half_width: float = 560.0

@export_group("Health & Phases")
@export var max_hp: int = 250
@export var phase2_hp_ratio: float = 0.5
@export var hurt_invuln_time: float = 0.20
@export var attack_damage: int = 2
@export var bits_dropped: int = 0

@export_group("Movement & Attacks")
@export var stalk_speed: float = 175.0
@export var dash_speed: float = 540.0
@export var slam_jump_velocity: float = -540.0
@export var shockwave_speed: float = 360.0
@export var bolt_speed: float = 345.0


# ==============================================================================
# 3. STATE & NODE REFERENCES
# ==============================================================================
enum State {
	DORMANT,
	RECOVER,
	STALK,
	DASH_WINDUP,
	DASHING,
	SLAM_WINDUP,
	SLAM_AIR,
	VOLLEY_CHARGE,
	PHASE_SHIFT,
	WAIT_FOR_GUARDS,
	DEFEATED
}

@onready var sprite: AnimatedSprite2D = $AnimatedSprite2D
@onready var hurtbox: Area2D = $Hurtbox
@onready var damage_zone: Area2D = $DamageZone
@onready var wall_ray: RayCast2D = $WallRay

var gravity: float = ProjectSettings.get_setting("physics/2d/default_gravity")
var hp: int = max_hp
var phase: int = 1
var facing: int = -1 # -1 = left, 1 = right
var is_dead: bool = false

var _state: State = State.DORMANT
var _state_timer: float = 0.0
var _charge_duration: float = 0.0
var _charge_spark_timer: float = 0.0
var _hurt_cd: float = 0.0
var _flash_timer: float = 0.0
var _afterimage_timer: float = 0.0
var _dash_chains_left: int = 0
var _last_attack_index: int = -1
var _slam_target_x: float = 0.0
var _slam_landed: bool = false
var _phase2_triggered: bool = false
var _summoned_reinforcement: bool = false
var _pending_guard_spawns: int = 0
var _guard_callout_timer: float = 0.0
var _last_guard_count: int = -1
var _guard_alert_emitted: bool = false
var _post_alert_projectile_clear_pending: bool = false
var _dropping_through: bool = false

var _volley_aim_dir: Vector2 = Vector2.LEFT
var _volley_aim_locked: bool = false
var _active_telegraphs: Array[Node] = []
var _dash_line: Line2D = null
var _slam_marker: Node2D = null
var _volley_aim_line: Line2D = null
var _charge_orb: Polygon2D = null

var _home_pos: Vector2 = Vector2.ZERO
var _arena_min_x: float = 0.0
var _arena_max_x: float = 0.0
var _patch: CharacterBody2D = null
var _patch_ignored: bool = false
var _base_sprite_scale: Vector2 = Vector2(0.42, 0.42)
var _base_sprite_pos: Vector2 = Vector2(0.0, -8.0)


# ==============================================================================
# 4. LIFECYCLE
# ==============================================================================
func _ready() -> void:
	add_to_group("boss")
	collision_layer = 4 # Layer 3: Enemies pass through Patch and each other
	collision_mask = 1  # Collide with World / Terrain

	hp = max_hp
	_home_pos = global_position
	_arena_min_x = _home_pos.x - arena_half_width
	_arena_max_x = _home_pos.x + arena_half_width
	_base_sprite_scale = sprite.scale
	_base_sprite_pos = sprite.position

	hurtbox.add_to_group("enemy_hurtbox")
	hurtbox.area_entered.connect(_on_hurtbox_area_entered)
	damage_zone.body_entered.connect(_on_damage_zone_body_entered)

	_update_facing(-1)
	sprite.play(&"Idle")
	_ensure_patch_ref()


func _physics_process(delta: float) -> void:
	_tick_visual_timers(delta)

	if is_dead:
		collision_mask = 1
		_dropping_through = false
		velocity.x = move_toward(velocity.x, 0.0, 900.0 * delta)
		_apply_gravity(delta)
		move_and_slide()
		return

	_ensure_patch_ref()

	if _state == State.DORMANT:
		collision_mask = 1
		_apply_gravity(delta)
		velocity.x = 0.0
		move_and_slide()
		if _patch != null and is_instance_valid(_patch) and not _patch.is_dead:
			if abs(_patch.global_position.x - global_position.x) <= activation_range:
				activate_boss()
		return

	# Pause aggression gracefully if Patch dies
	if _patch == null or not is_instance_valid(_patch) or _patch.is_dead:
		_clear_telegraphs()
		_cleanup_slam_marker()
		if _state == State.WAIT_FOR_GUARDS:
			velocity = Vector2.ZERO
			return
		_update_platform_passthrough()
		velocity.x = move_toward(velocity.x, 0.0, 800.0 * delta)
		_apply_gravity(delta)
		move_and_slide()
		_enforce_floor_safety()
		sprite.position = _base_sprite_pos
		if sprite.animation != &"Idle":
			sprite.play(&"Idle")
		return

	_process_state(delta)
	if _state == State.WAIT_FOR_GUARDS:
		return
	_update_platform_passthrough()
	_clamp_to_arena()
	move_and_slide()
	_enforce_floor_safety()
	_check_attack_overlap()


# ==============================================================================
# 5. ACTIVATION & STATE MACHINE
# ==============================================================================
func activate_boss() -> void:
	if _state != State.DORMANT or is_dead:
		return
	_ensure_patch_ref()
	if _patch != null and is_instance_valid(_patch):
		_face_patch()
	_spawn_glitch_burst(global_position, Color("#FF3D6E"), Color("#FFE14D"), 14)
	_spawn_callout("KERNEL LOCKED // ERASE PATCH!", Color("#FF3D6E"))
	AudioManager.play_sfx("boss_roar", 0.0, 1.0, 0.03)
	boss_activated.emit(boss_name, hp, max_hp)
	_enter_state(State.RECOVER, 0.75)


func _enter_state(new_state: State, duration: float = 0.0) -> void:
	_clear_telegraphs()
	if new_state != State.SLAM_AIR:
		_cleanup_slam_marker()

	_state = new_state
	_state_timer = duration
	_charge_duration = maxf(duration, 0.01)
	_charge_spark_timer = 0.0
	sprite.scale = _base_sprite_scale
	sprite.position = _base_sprite_pos
	sprite.speed_scale = 1.0
	if _flash_timer <= 0.0:
		sprite.modulate = Color(1.18, 0.86, 1.0, 1.0) if phase == 2 and not is_dead else Color.WHITE

	match new_state:
		State.RECOVER:
			velocity.x = 0.0
			sprite.play(&"Idle")
		State.STALK:
			sprite.play(&"Move")
		State.DASH_WINDUP:
			_face_patch()
			velocity.x = -facing * 65.0
			sprite.play(&"Idle")
			_spawn_charge_ring(Color("#FF3D6E"), duration)
			_spawn_dash_telegraph_line()
			_spawn_callout("CHARGE!", Color("#FFE14D"))
		State.DASHING:
			AudioManager.play_sfx("boss_dash", -1.0)
			var speed_mult: float = 1.10 if phase == 2 else 1.0
			velocity.x = facing * dash_speed * speed_mult
			velocity.y = 0.0
			_afterimage_timer = 0.0
			sprite.play(&"Move")
			sprite.speed_scale = 1.45
		State.SLAM_WINDUP:
			_face_patch()
			velocity.x = 0.0
			var target_x: float = _patch.global_position.x if _patch != null and is_instance_valid(_patch) else global_position.x
			_slam_target_x = clampf(target_x, _arena_min_x + 48.0, _arena_max_x - 48.0)
			_slam_landed = false
			sprite.play(&"Attack")
			sprite.frame = 0
			sprite.pause()
			_spawn_charge_ring(Color("#FFE14D"), duration)
			_spawn_slam_target_marker(_slam_target_x)
			_spawn_callout("SLAM!", Color("#FFE14D"))
		State.SLAM_AIR:
			sprite.play(&"Attack")
			sprite.frame = 1
			var jump_mult: float = 1.04 if phase == 2 else 1.0
			velocity.y = slam_jump_velocity * jump_mult
			var dist_x: float = _slam_target_x - global_position.x
			var air_time: float = maxf(abs(2.0 * velocity.y / maxf(gravity, 1.0)), 0.58)
			velocity.x = clampf(dist_x / air_time, -420.0, 420.0)
		State.VOLLEY_CHARGE:
			_face_patch()
			velocity.x = 0.0
			_volley_aim_locked = false
			_volley_aim_dir = _compute_aim_dir_to_patch()
			sprite.play(&"Idle")
			_spawn_charge_ring(Color("#A855F7"), duration)
			_spawn_volley_charge_visuals()
			_spawn_callout("0xFF", Color("#FF3D6E"))
		State.PHASE_SHIFT:
			_cleanup_slam_marker()
			_clear_all_projectiles()
			velocity = Vector2.ZERO
			sprite.play(&"Hit")
			_spawn_glitch_burst(global_position, Color("#FF3D6E"), Color("#FFE14D"), 22)
			_spawn_callout("OVERCLOCK CORRUPTION!!", Color("#FFE14D"))
			_shake_camera(10.0, 0.4)
			AudioManager.play_sfx("boss_roar", 0.5, 1.12, 0.02)
			_mark_phase2_guards_for_full_heal()
			phase_changed.emit(2)
		State.WAIT_FOR_GUARDS:
			_cleanup_slam_marker()
			_clear_all_projectiles()
			velocity = Vector2.ZERO
			_dropping_through = false
			_guard_callout_timer = 2.6
			_last_guard_count = -1
			_guard_alert_emitted = false
			_post_alert_projectile_clear_pending = false
			visible = false
			collision_layer = 0
			collision_mask = 0
			hurtbox.set_deferred("monitoring", false)
			hurtbox.set_deferred("monitorable", false)
			damage_zone.set_deferred("monitoring", false)
			damage_zone.set_deferred("monitorable", false)
			AudioManager.play_sfx("boss_blink", 0.0, 0.92, 0.02)
			_spawn_glitch_burst(global_position, Color("#A855F7"), Color("#FF3D6E"), 20)
			_spawn_callout("DEFEAT THE GUARDS FIRST!", Color("#FFE14D"))
			_mark_phase2_guards_for_full_heal()
			global_position = _home_pos
		State.DEFEATED:
			is_dead = true
			collision_mask = 1
			_dropping_through = false
			_cleanup_slam_marker()
			velocity = Vector2(facing * -90.0, -140.0)
			hurtbox.set_deferred("monitoring", false)
			hurtbox.set_deferred("monitorable", false)
			damage_zone.set_deferred("monitoring", false)
			damage_zone.set_deferred("monitorable", false)
			sprite.modulate = Color.WHITE
			sprite.play(&"Death")


func _process_state(delta: float) -> void:
	_state_timer -= delta
	var charge_progress: float = clampf(1.0 - _state_timer / maxf(_charge_duration, 0.01), 0.0, 1.0)

	match _state:
		State.RECOVER:
			_apply_gravity(delta)
			velocity.x = move_toward(velocity.x, 0.0, 900.0 * delta)
			_face_patch()
			if _state_timer <= 0.0:
				_choose_next_action()

		State.STALK:
			_apply_gravity(delta)
			_face_patch()
			var speed_mult: float = 1.12 if phase == 2 else 1.0
			velocity.x = facing * stalk_speed * speed_mult
			if abs(_patch.global_position.x - global_position.x) < 190.0 or _state_timer <= 0.0:
				_choose_attack()

		State.DASH_WINDUP:
			_apply_gravity(delta)
			velocity.x = move_toward(velocity.x, 0.0, 420.0 * delta)
			sprite.scale = _base_sprite_scale * Vector2(lerpf(1.0, 0.85, charge_progress), lerpf(1.0, 1.12, charge_progress))
			if _flash_timer <= 0.0:
				sprite.modulate = Color.WHITE.lerp(Color(1.85, 0.65, 0.78, 1.0), charge_progress)
			if charge_progress > 0.65:
				sprite.position = _base_sprite_pos + Vector2(randf_range(-3.0, 3.0), 0.0)
			_tick_charge_sparks(delta, Color("#FF3D6E"), Color("#FFE14D"))
			if is_instance_valid(_dash_line):
				_dash_line.default_color = Color("#FF3D6E", lerpf(0.32, 0.92, charge_progress))
			if _state_timer <= 0.0:
				sprite.scale = _base_sprite_scale
				sprite.position = _base_sprite_pos
				_enter_state(State.DASHING, 0.46 if phase == 1 else 0.42)

		State.DASHING:
			_apply_gravity(delta)
			_afterimage_timer -= delta
			if _afterimage_timer <= 0.0:
				_afterimage_timer = 0.06
				_spawn_afterimage()

			var at_left_edge: bool = facing < 0 and global_position.x <= _arena_min_x + 20.0
			var at_right_edge: bool = facing > 0 and global_position.x >= _arena_max_x - 20.0
			var hit_edge: bool = is_on_wall() or at_left_edge or at_right_edge
			if hit_edge or _state_timer <= 0.0:
				sprite.speed_scale = 1.0
				velocity.x *= 0.2
				if _dash_chains_left > 0:
					_dash_chains_left -= 1
					_enter_state(State.DASH_WINDUP, 0.48)
				else:
					_enter_state(State.RECOVER, 0.68 if phase == 1 else 0.56)

		State.SLAM_WINDUP:
			_apply_gravity(delta)
			sprite.scale = _base_sprite_scale * Vector2(lerpf(1.0, 1.18, charge_progress), lerpf(1.0, 0.80, charge_progress))
			if _flash_timer <= 0.0:
				sprite.modulate = Color.WHITE.lerp(Color(1.85, 1.48, 0.62, 1.0), charge_progress)
			_tick_charge_sparks(delta, Color("#FFE14D"), Color("#FF3D6E"))
			if _state_timer <= 0.0:
				sprite.scale = _base_sprite_scale
				_enter_state(State.SLAM_AIR, 1.65)

		State.SLAM_AIR:
			var fall_boost: float = 1.25 if velocity.y > 0.0 else 1.0
			velocity.y += gravity * fall_boost * delta
			if velocity.y > 0.0 and is_on_floor() and not _slam_landed:
				_slam_landed = true
				_cleanup_slam_marker()
				_on_slam_impact()
				_enter_state(State.RECOVER, 0.85 if phase == 1 else 0.68)
			elif _state_timer <= 0.0:
				_cleanup_slam_marker()
				_enter_state(State.RECOVER, 0.68 if phase == 1 else 0.55)

		State.VOLLEY_CHARGE:
			_apply_gravity(delta)
			# Lock aim direction during the final 0.20s so Patch gets a guaranteed dodge window
			if not _volley_aim_locked:
				_face_patch()
				_volley_aim_dir = _compute_aim_dir_to_patch()
				if _state_timer <= 0.20:
					_volley_aim_locked = true
			sprite.scale = _base_sprite_scale * lerpf(1.0, 1.10, charge_progress)
			if _flash_timer <= 0.0:
				sprite.modulate = Color.WHITE.lerp(Color(1.55, 0.72, 1.85, 1.0), charge_progress)
			_update_volley_charge_visuals(charge_progress)
			_tick_charge_sparks(delta, Color("#A855F7"), Color("#FF3D6E"))
			if _state_timer <= 0.0:
				_fire_glitch_volley()
				_enter_state(State.RECOVER, 0.78 if phase == 1 else 0.62)

		State.PHASE_SHIFT:
			_apply_gravity(delta)
			velocity.x = 0.0
			_clear_all_projectiles()
			if _state_timer <= 0.0:
				_clear_all_projectiles()
				if not _summoned_reinforcement:
					_summoned_reinforcement = true
					_summon_phase2_reinforcements()
				if _pending_guard_spawns > 0 or _count_living_guards() > 0:
					_enter_state(State.WAIT_FOR_GUARDS, 0.0)
				else:
					_enter_state(State.RECOVER, 0.70)

		State.WAIT_FOR_GUARDS:
			velocity = Vector2.ZERO
			if _pending_guard_spawns > 0:
				_clear_all_projectiles()
				return
			var remaining: int = _count_living_guards()
			if remaining <= 0:
				if _guard_alert_emitted:
					guards_cleared.emit()
				_reappear_after_guards()
				return
			if not _guard_alert_emitted:
				_guard_alert_emitted = true
				_last_guard_count = remaining
				_guard_callout_timer = 2.8
				_clear_all_projectiles()
				_post_alert_projectile_clear_pending = true
				guards_phase_started.emit(remaining)
				guards_count_changed.emit(remaining)
				return
			if _post_alert_projectile_clear_pending:
				_post_alert_projectile_clear_pending = false
				_clear_all_projectiles()
			_guard_callout_timer -= delta
			var count_changed: bool = remaining != _last_guard_count
			if count_changed or _guard_callout_timer <= 0.0:
				_last_guard_count = remaining
				_guard_callout_timer = 2.8
				if count_changed:
					guards_count_changed.emit(remaining)
				var msg: String = "GUARDS LEFT: %d" % remaining
				var pos: Vector2 = (_patch.global_position if (_patch != null and is_instance_valid(_patch)) else _home_pos) + Vector2(-140.0, -108.0)
				_spawn_callout_at(pos, msg, Color("#FFE14D"))


func _choose_next_action() -> void:
	if _patch == null or not is_instance_valid(_patch):
		return
	var dist: float = abs(_patch.global_position.x - global_position.x)
	if dist > 260.0 and randf() < 0.45:
		_enter_state(State.STALK, 0.95 if phase == 1 else 0.75)
	else:
		_choose_attack()


func _choose_attack() -> void:
	# Phase 2 occasionally blinks behind Patch, then gives extra charge time
	var blink_extra_windup: float = 0.0
	if phase == 2 and randf() < 0.25:
		_perform_glitch_blink()
		blink_extra_windup = 0.22

	var options: Array[int] = [0, 1, 2]
	options.erase(_last_attack_index)
	var pick: int = options[randi() % options.size()]
	_last_attack_index = pick

	match pick:
		0: # Corrupt Dash
			_dash_chains_left = 1 if phase == 2 else 0 # 1 dash in P1, 2 chained dashes in P2
			_enter_state(State.DASH_WINDUP, (0.62 if phase == 1 else 0.50) + blink_extra_windup)
		1: # Spin Slam + Shockwaves
			_enter_state(State.SLAM_WINDUP, (0.58 if phase == 1 else 0.48) + blink_extra_windup)
		2: # Glitch Bolt Volley
			_enter_state(State.VOLLEY_CHARGE, (0.68 if phase == 1 else 0.56) + blink_extra_windup)


func _is_body_attack_active() -> bool:
	return not is_dead and (_state == State.DASHING or _state == State.SLAM_AIR)


# ==============================================================================
# 6. SPECIAL ATTACKS & PROJECTILES
# ==============================================================================
func _on_slam_impact() -> void:
	AudioManager.play_sfx("boss_slam", 0.5, 1.0, 0.04)
	velocity.x = 0.0
	sprite.frame = 6
	_shake_camera(7.5, 0.22)
	_spawn_glitch_burst(global_position + Vector2(0.0, 50.0), Color("#FF3D6E"), Color("#FFE14D"), 14)
	_fire_shockwaves()


func _fire_shockwaves() -> void:
	var speed: float = shockwave_speed * (1.10 if phase == 2 else 1.0)
	var floor_y: float = _home_pos.y + 42.0
	for dir in [-1, 1]:
		_spawn_shockwave(Vector2(global_position.x + dir * 28.0, floor_y), dir, speed)


func _spawn_shockwave(origin: Vector2, dir: int, speed: float) -> void:
	var parent_node: Node = get_parent()
	if parent_node == null:
		return

	var wave := Area2D.new()
	wave.add_to_group("boss_projectile")

	var col := CollisionShape2D.new()
	var rect := RectangleShape2D.new()
	rect.size = Vector2(36.0, 26.0)
	col.shape = rect
	wave.add_child(col)

	var outer := Polygon2D.new()
	outer.polygon = PackedVector2Array([
		Vector2(-20, 14), Vector2(-10, -14), Vector2(6, -18),
		Vector2(22, 2), Vector2(18, 14)
	])
	outer.scale.x = float(dir)
	outer.color = Color("#FF3D6E")
	wave.add_child(outer)

	var core := Polygon2D.new()
	core.polygon = PackedVector2Array([
		Vector2(-10, 12), Vector2(-2, -8), Vector2(12, 4), Vector2(10, 12)
	])
	core.scale.x = float(dir)
	core.color = Color("#FFE14D")
	wave.add_child(core)

	parent_node.add_child(wave)
	wave.global_position = origin

	var hit_flag := {"done": false}
	wave.body_entered.connect(func(body: Node2D) -> void:
		if hit_flag["done"] or not is_instance_valid(wave) or wave.is_queued_for_deletion() or body == self:
			return
		if body.is_in_group("player") and body.has_method("take_damage"):
			hit_flag["done"] = true
			body.take_damage(attack_damage, dir)
			wave.queue_free()
		elif body is StaticBody2D:
			hit_flag["done"] = true
			wave.queue_free()
	)

	var travel_dist: float = 580.0
	var duration: float = travel_dist / maxf(speed, 1.0)
	var min_x: float = _arena_min_x - 160.0
	var max_x: float = _arena_max_x + 160.0
	var tw := wave.create_tween().set_parallel(true)
	tw.set_process_mode(Tween.TWEEN_PROCESS_PHYSICS)
	tw.tween_method(func(x_pos: float) -> void:
		if not is_instance_valid(wave):
			return
		if x_pos < min_x or x_pos > max_x:
			wave.queue_free()
			return
		wave.global_position.x = x_pos
	, origin.x, origin.x + float(dir) * travel_dist, duration)
	tw.tween_property(wave, "modulate:a", 0.0, 0.25).set_delay(maxf(duration - 0.25, 0.1))
	tw.chain().tween_callback(func() -> void:
		if is_instance_valid(wave):
			wave.queue_free()
	)


func _compute_aim_dir_to_patch() -> Vector2:
	if _patch == null or not is_instance_valid(_patch):
		return Vector2(float(facing), 0.0)
	var origin: Vector2 = global_position + Vector2(facing * 32.0, -18.0)
	var delta_vec: Vector2 = _patch.global_position - origin
	return delta_vec.normalized() if delta_vec.length_squared() > 0.01 else Vector2(float(facing), 0.0)


func _fire_glitch_volley() -> void:
	AudioManager.play_sfx("boss_volley", -1.0)
	var origin: Vector2 = global_position + Vector2(facing * 32.0, -18.0)
	var base_dir: Vector2 = _volley_aim_dir if _volley_aim_dir.length_squared() > 0.01 else Vector2(float(facing), 0.0)
	# Tight, dodgeable cones: P1 = 3 bolts x 11 deg (22 deg total), P2 = 4 bolts x 9.5 deg (28.5 deg total)
	var count: int = 4 if phase == 2 else 3
	var spread_deg: float = 9.5 if phase == 2 else 11.0
	var speed: float = bolt_speed * (1.08 if phase == 2 else 1.0)

	for i in count:
		var offset_index: float = float(i) - float(count - 1) * 0.5
		var dir_vec: Vector2 = base_dir.rotated(deg_to_rad(offset_index * spread_deg))
		_spawn_glitch_bolt(origin, dir_vec, speed)


func _spawn_glitch_bolt(origin: Vector2, dir_vec: Vector2, speed: float) -> void:
	var parent_node: Node = get_parent()
	if parent_node == null:
		return

	var bolt := Area2D.new()
	bolt.add_to_group("boss_projectile")

	var col := CollisionShape2D.new()
	var circle := CircleShape2D.new()
	circle.radius = 9.0
	col.shape = circle
	bolt.add_child(col)

	var diamond := Polygon2D.new()
	diamond.polygon = PackedVector2Array([
		Vector2(0, -11), Vector2(11, 0), Vector2(0, 11), Vector2(-11, 0)
	])
	diamond.color = Color("#FF3D6E")
	bolt.add_child(diamond)

	var inner := Polygon2D.new()
	inner.polygon = PackedVector2Array([
		Vector2(0, -5), Vector2(5, 0), Vector2(0, 5), Vector2(-5, 0)
	])
	inner.color = Color("#FFE14D")
	bolt.add_child(inner)

	parent_node.add_child(bolt)
	bolt.global_position = origin

	var hit_flag := {"done": false}
	bolt.body_entered.connect(func(body: Node2D) -> void:
		if hit_flag["done"] or not is_instance_valid(bolt) or bolt.is_queued_for_deletion() or body == self:
			return
		if body.is_in_group("player") and body.has_method("take_damage"):
			hit_flag["done"] = true
			var kb: int = -1 if dir_vec.x < 0.0 else 1
			body.take_damage(attack_damage, kb)
			bolt.queue_free()
		elif body is StaticBody2D:
			hit_flag["done"] = true
			bolt.queue_free()
	)

	var lifetime: float = 2.4
	var min_x: float = _arena_min_x - 180.0
	var max_x: float = _arena_max_x + 180.0
	var floor_kill_y: float = _home_pos.y + 58.0
	var ceil_kill_y: float = _home_pos.y - 680.0
	var target_pos: Vector2 = origin + dir_vec * speed * lifetime
	var tw := bolt.create_tween().set_parallel(true)
	tw.set_process_mode(Tween.TWEEN_PROCESS_PHYSICS)
	tw.tween_method(func(pos: Vector2) -> void:
		if not is_instance_valid(bolt):
			return
		if pos.x < min_x or pos.x > max_x or pos.y >= floor_kill_y or pos.y < ceil_kill_y:
			bolt.queue_free()
			return
		bolt.global_position = pos
	, origin, target_pos, lifetime)
	tw.tween_property(diamond, "rotation", TAU * 3.0, lifetime)
	tw.chain().tween_callback(func() -> void:
		if is_instance_valid(bolt):
			bolt.queue_free()
	)


func _perform_glitch_blink() -> void:
	if _patch == null or not is_instance_valid(_patch):
		return
	AudioManager.play_sfx("boss_blink", -1.5)
	_spawn_glitch_burst(global_position, Color("#A855F7"), Color("#FF3D6E"), 10)
	var side: float = -1.0 if _patch.global_position.x > _home_pos.x else 1.0
	var target_x: float = clampf(_patch.global_position.x + side * 260.0, _arena_min_x + 60.0, _arena_max_x - 60.0)
	collision_mask = 1
	_dropping_through = false
	global_position = Vector2(target_x, _home_pos.y)
	_face_patch()
	_spawn_glitch_burst(global_position, Color("#FFE14D"), Color("#FF3D6E"), 10)
	_spawn_callout("BLINK", Color("#A855F7"))


func _summon_phase2_reinforcements() -> void:
	var sides: Array[float] = [-1.0, 1.0]
	for side in sides:
		_spawn_phase2_bug(side)
		_spawn_phase2_drone(side)


func _spawn_phase2_bug(side: float) -> void:
	var parent_node: Node = get_parent()
	if not ResourceLoader.exists(BUG_SCENE_PATH) or parent_node == null:
		return
	var bug_scene := load(BUG_SCENE_PATH) as PackedScene
	if bug_scene == null:
		return
	var bug := bug_scene.instantiate() as Node2D
	if bug == null:
		return
	var spawn_x: float = clampf(_home_pos.x + side * 260.0, _arena_min_x + 80.0, _arena_max_x - 80.0)
	var spawn_pos := Vector2(spawn_x, _home_pos.y + 34.0)
	_spawn_glitch_burst(spawn_pos, Color("#FF3D6E"), Color("#FFE14D"), 8)
	_pending_guard_spawns += 1
	call_deferred("_finish_summon_bug", parent_node, bug, spawn_pos)


func _spawn_phase2_drone(side: float) -> void:
	var parent_node: Node = get_parent()
	if not ResourceLoader.exists(DRONE_SCENE_PATH) or parent_node == null:
		return
	var drone_scene := load(DRONE_SCENE_PATH) as PackedScene
	if drone_scene == null:
		return
	var drone := drone_scene.instantiate() as Node2D
	if drone == null:
		return
	var spawn_x: float = clampf(_home_pos.x + side * 320.0, _arena_min_x + 90.0, _arena_max_x - 90.0)
	var spawn_pos := Vector2(spawn_x, _home_pos.y - 254.0)
	_spawn_glitch_burst(spawn_pos, Color("#7CF5FF"), Color("#FF3D6E"), 8)
	_pending_guard_spawns += 1
	call_deferred("_finish_summon_drone", parent_node, drone, spawn_pos)


func _finish_summon_bug(parent_node: Node, bug: Node2D, spawn_pos: Vector2) -> void:
	_pending_guard_spawns = maxi(_pending_guard_spawns - 1, 0)
	if not is_instance_valid(parent_node) or not is_instance_valid(bug):
		return
	var target_parent: Node = parent_node.get_node_or_null("Enemies")
	if target_parent == null:
		target_parent = parent_node

	bug.modulate = Color(1.25, 0.72, 0.95, 1.0)
	bug.set("max_hp", 4)
	bug.set("bits_dropped", 0)
	bug.set("attack_damage", attack_damage)
	bug.set("patrol_speed", 115.0)
	bug.set("lunge_speed", 300.0)
	bug.set("telegraph_time", 0.42)
	bug.set("attack_cooldown", 1.25)
	bug.set("drop_health_on_death", true)
	bug.set("health_drop_full_hp", 1)

	if target_parent is Node2D:
		bug.position = (target_parent as Node2D).to_local(spawn_pos)
	else:
		bug.position = spawn_pos
	target_parent.add_child(bug)
	bug.global_position = spawn_pos


func _finish_summon_drone(parent_node: Node, drone: Node2D, spawn_pos: Vector2) -> void:
	_pending_guard_spawns = maxi(_pending_guard_spawns - 1, 0)
	if not is_instance_valid(parent_node) or not is_instance_valid(drone):
		return
	var target_parent: Node = parent_node.get_node_or_null("Enemies")
	if target_parent == null:
		target_parent = parent_node

	drone.modulate = Color(1.25, 0.72, 0.95, 1.0)
	drone.set("max_hp", 6)
	drone.set("bits_dropped", 0)
	drone.set("orb_damage", 1)
	drone.set("patrol_speed", 110.0)
	drone.set("patrol_distance", 85.0)
	drone.set("bob_speed", 3.8)
	drone.set("detect_range", 520.0)
	drone.set("fire_cooldown", 2.2)
	drone.set("telegraph_duration", 0.60)
	drone.set("orb_speed", 365.0)
	drone.set("drop_health_on_death", true)
	drone.set("health_drop_full_hp", 1)

	if target_parent is Node2D:
		drone.position = (target_parent as Node2D).to_local(spawn_pos)
	else:
		drone.position = spawn_pos
	target_parent.add_child(drone)
	drone.global_position = spawn_pos

func _count_living_guards() -> int:
	if get_tree() == null:
		return 0
	var count: int = 0
	for node in get_tree().get_nodes_in_group("enemy"):
		if node == self or not is_instance_valid(node) or node.is_queued_for_deletion():
			continue
		if bool(node.get("is_dead")):
			continue
		count += 1
	return count


func _reappear_after_guards() -> void:
	global_position = _home_pos
	velocity = Vector2.ZERO
	_dropping_through = false
	visible = true
	collision_layer = 4
	collision_mask = 1
	hurtbox.set_deferred("monitoring", true)
	hurtbox.set_deferred("monitorable", true)
	damage_zone.set_deferred("monitoring", true)
	damage_zone.set_deferred("monitorable", true)
	sprite.visible = true
	sprite.modulate = Color(1.18, 0.86, 1.0, 1.0)
	_face_patch()
	_shake_camera(7.5, 0.30)
	AudioManager.play_sfx("boss_roar", 0.3, 1.08, 0.02)
	_spawn_glitch_burst(global_position, Color("#7CF5FF"), Color("#FF3D6E"), 22)
	_spawn_callout("GUARDS PURGED // I RETURN!", Color("#FF3D6E"))
	_enter_state(State.RECOVER, 0.85)


# ==============================================================================
# 7. DAMAGE, PHASE TRANSITION & DEFEAT
# ==============================================================================
func _on_hurtbox_area_entered(area: Area2D) -> void:
	if is_dead or not area.is_in_group("player_attack") or _hurt_cd > 0.0:
		return
	if _state == State.PHASE_SHIFT:
		return

	if _state == State.DORMANT:
		activate_boss()

	var dmg: int = int(area.get_meta("damage", 1))
	var is_crit: bool = bool(area.get_meta("is_crit", false))
	var kb_dir: int = int(area.get_meta("knockback_dir", 1))

	hp = maxi(hp - dmg, 0)
	_hurt_cd = hurt_invuln_time
	_flash_timer = 0.14
	sprite.modulate = Color(2.2, 0.9, 1.1, 1.0)
	velocity.x += kb_dir * 75.0 # Boss poise: resists heavy knockback

	_spawn_damage_number(dmg, is_crit)
	_spawn_glitch_burst(global_position + Vector2(0.0, -10.0), Color("#7CF5FF"), Color("#FF3D6E"), 6)
	health_changed.emit(hp, max_hp, phase)

	if hp <= 0:
		_trigger_defeat()
		return
	AudioManager.play_sfx("enemy_hit", -1.5)

	if not _phase2_triggered and float(hp) / float(maxi(max_hp, 1)) <= phase2_hp_ratio:
		_phase2_triggered = true
		phase = 2
		health_changed.emit(hp, max_hp, phase)
		_enter_state(State.PHASE_SHIFT, 1.1)


func _trigger_defeat() -> void:
	AudioManager.play_sfx("boss_defeat", 1.0, 1.0, 0.0)
	_enter_state(State.DEFEATED)
	_shake_camera(12.0, 0.55)
	_spawn_glitch_burst(global_position, Color("#FFC93C"), Color("#7CF5FF"), 24)
	_spawn_callout("FATAL ERROR // KERNEL PURGED", Color("#7CF5FF"))
	_drop_victory_bits()
	defeated.emit(global_position)


func _on_damage_zone_body_entered(body: Node2D) -> void:
	if not _is_body_attack_active():
		return
	if body.is_in_group("player") and body.has_method("take_damage"):
		var kb_dir: int = -1 if body.global_position.x < global_position.x else 1
		body.take_damage(attack_damage, kb_dir)


func _check_attack_overlap() -> void:
	if not _is_body_attack_active():
		return
	if _patch == null or not is_instance_valid(_patch) or _patch.is_dead or _patch.invuln_timer > 0.0:
		return
	if damage_zone.overlaps_body(_patch):
		var kb_dir: int = -1 if _patch.global_position.x < global_position.x else 1
		_patch.take_damage(attack_damage, kb_dir)


# ==============================================================================
# 8. HELPERS, CHARGE TELEGRAPHS & VISUAL FX
# ==============================================================================
func _ensure_patch_ref() -> void:
	if _patch != null and is_instance_valid(_patch):
		if not _patch_ignored:
			_ignore_patch_collision()
		return
	_patch_ignored = false
	var players: Array[Node] = get_tree().get_nodes_in_group("player")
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
	_patch_ignored = true


func _face_patch() -> void:
	if _patch == null or not is_instance_valid(_patch):
		return
	var dx: float = _patch.global_position.x - global_position.x
	if abs(dx) > 12.0:
		_update_facing(1 if dx > 0.0 else -1)


func _update_facing(new_dir: int) -> void:
	facing = new_dir
	# Lord-Glitch_Frames.svg faces RIGHT by default
	sprite.flip_h = facing < 0
	if wall_ray != null:
		wall_ray.target_position = Vector2(46.0 * facing, 0.0)


func _tick_visual_timers(delta: float) -> void:
	if _hurt_cd > 0.0:
		_hurt_cd = maxf(_hurt_cd - delta, 0.0)
	if _flash_timer > 0.0:
		_flash_timer = maxf(_flash_timer - delta, 0.0)
		if _flash_timer <= 0.0 and _state != State.DASH_WINDUP and _state != State.SLAM_WINDUP and _state != State.VOLLEY_CHARGE:
			sprite.modulate = Color(1.18, 0.86, 1.0, 1.0) if phase == 2 and not is_dead else Color.WHITE


func _update_platform_passthrough() -> void:
	var drop_restore_y: float = _home_pos.y - 30.0
	if _state == State.SLAM_AIR:
		_dropping_through = false
		if velocity.y <= 0.0 or global_position.y < drop_restore_y:
			collision_mask = 0
		else:
			collision_mask = 1
		return

	if not _dropping_through and is_on_floor() and global_position.y < _home_pos.y - 24.0:
		_dropping_through = true
		collision_mask = 0
		velocity.y = maxf(velocity.y, 120.0)
		return

	if _dropping_through:
		if global_position.y >= drop_restore_y:
			collision_mask = 1
			_dropping_through = false
		else:
			collision_mask = 0
	else:
		collision_mask = 1


func _enforce_floor_safety() -> void:
	if (_dropping_through or _state == State.SLAM_AIR) and global_position.y > _home_pos.y + 8.0:
		global_position.y = _home_pos.y + 2.0
		velocity.y = maxf(velocity.y, 0.0)
		collision_mask = 1
		_dropping_through = false


func _apply_gravity(delta: float) -> void:
	if not is_on_floor():
		velocity.y += gravity * delta


func _clamp_to_arena() -> void:
	if global_position.x < _arena_min_x:
		global_position.x = _arena_min_x
		if velocity.x < 0.0:
			velocity.x = 0.0
	elif global_position.x > _arena_max_x:
		global_position.x = _arena_max_x
		if velocity.x > 0.0:
			velocity.x = 0.0


func _clear_telegraphs() -> void:
	for node in _active_telegraphs:
		if is_instance_valid(node):
			node.queue_free()
	_active_telegraphs.clear()
	_dash_line = null
	_volley_aim_line = null
	_charge_orb = null


func _cleanup_slam_marker() -> void:
	if _slam_marker != null and is_instance_valid(_slam_marker):
		_slam_marker.queue_free()
	_slam_marker = null


func _spawn_charge_ring(color: Color, duration: float) -> void:
	var parent_node: Node = get_parent()
	if parent_node == null:
		return

	# Inward-shrinking ring that reaches the boss right as the attack fires
	var ring := Line2D.new()
	ring.closed = true
	ring.width = 4.5
	ring.default_color = color
	ring.z_index = 14
	var segments: int = 24
	var radius: float = 54.0
	for i in segments:
		var ang: float = TAU * float(i) / float(segments)
		ring.add_point(Vector2(cos(ang), sin(ang)) * radius)

	ring.scale = Vector2(1.55, 1.55)
	parent_node.add_child(ring)
	ring.global_position = global_position
	_active_telegraphs.append(ring)

	var tw := ring.create_tween().set_parallel(true)
	tw.tween_property(ring, "scale", Vector2(0.45, 0.45), maxf(duration, 0.12)).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tw.tween_property(ring, "modulate:a", 1.0, maxf(duration * 0.4, 0.08))
	tw.tween_method(func(_v: float) -> void:
		if is_instance_valid(ring):
			ring.global_position = global_position
	, 0.0, 1.0, maxf(duration, 0.12))


func _spawn_dash_telegraph_line() -> void:
	var parent_node: Node = get_parent()
	if parent_node == null:
		return

	var line := Line2D.new()
	line.width = 6.0
	line.default_color = Color("#FF3D6E", 0.35)
	line.z_index = 13
	var start_pt := Vector2(global_position.x + facing * 24.0, _home_pos.y + 38.0)
	var end_x: float = clampf(start_pt.x + facing * 340.0, _arena_min_x, _arena_max_x)
	line.add_point(start_pt)
	line.add_point(Vector2(end_x, _home_pos.y + 38.0))
	parent_node.add_child(line)
	_dash_line = line
	_active_telegraphs.append(line)


func _spawn_slam_target_marker(target_x: float) -> void:
	_cleanup_slam_marker()
	var parent_node: Node = get_parent()
	if parent_node == null:
		return

	var marker := Node2D.new()
	marker.z_index = 13
	marker.global_position = Vector2(target_x, _home_pos.y + 48.0)

	var strip := Polygon2D.new()
	strip.polygon = PackedVector2Array([
		Vector2(-46, -6), Vector2(46, -6), Vector2(54, 4), Vector2(-54, 4)
	])
	strip.color = Color("#FFE14D", 0.55)
	marker.add_child(strip)

	var beam := Line2D.new()
	beam.width = 3.0
	beam.default_color = Color("#FF3D6E", 0.45)
	beam.add_point(Vector2(0.0, 0.0))
	beam.add_point(Vector2(0.0, -240.0))
	marker.add_child(beam)

	parent_node.add_child(marker)
	_slam_marker = marker

	var pulse := marker.create_tween().set_loops()
	pulse.tween_property(strip, "modulate:a", 1.0, 0.14)
	pulse.tween_property(strip, "modulate:a", 0.4, 0.14)


func _spawn_volley_charge_visuals() -> void:
	var parent_node: Node = get_parent()
	if parent_node == null:
		return

	var line := Line2D.new()
	line.width = 2.5
	line.default_color = Color("#A855F7", 0.55)
	line.z_index = 13
	parent_node.add_child(line)
	_volley_aim_line = line
	_active_telegraphs.append(line)

	var orb := Polygon2D.new()
	orb.polygon = PackedVector2Array([
		Vector2(0, -14), Vector2(14, 0), Vector2(0, 14), Vector2(-14, 0)
	])
	orb.color = Color("#FFE14D", 0.90)
	orb.scale = Vector2(0.25, 0.25)
	orb.z_index = 15
	parent_node.add_child(orb)
	_charge_orb = orb
	_active_telegraphs.append(orb)

	_update_volley_charge_visuals(0.0)


func _update_volley_charge_visuals(charge_progress: float) -> void:
	var origin: Vector2 = global_position + Vector2(facing * 32.0, -18.0)
	if is_instance_valid(_charge_orb):
		_charge_orb.global_position = origin
		var s: float = lerpf(0.25, 1.15, charge_progress)
		_charge_orb.scale = Vector2(s, s)
		_charge_orb.rotation = charge_progress * TAU
		_charge_orb.color = Color("#FFE14D", 0.95) if _volley_aim_locked else Color("#A855F7", 0.85)
	if is_instance_valid(_volley_aim_line):
		_volley_aim_line.clear_points()
		_volley_aim_line.add_point(origin)
		_volley_aim_line.add_point(origin + _volley_aim_dir * 380.0)
		if _volley_aim_locked:
			_volley_aim_line.width = 4.0
			_volley_aim_line.default_color = Color("#FFE14D", 0.92)
		else:
			_volley_aim_line.width = 2.5
			_volley_aim_line.default_color = Color("#A855F7", 0.50)


func _tick_charge_sparks(delta: float, color_a: Color, color_b: Color) -> void:
	_charge_spark_timer -= delta
	if _charge_spark_timer > 0.0:
		return
	_charge_spark_timer = 0.08
	var parent_node: Node = get_parent()
	if parent_node == null:
		return

	var ang: float = randf() * TAU
	var start_pos: Vector2 = global_position + Vector2(cos(ang), sin(ang)) * randf_range(58.0, 82.0)
	var spark := Polygon2D.new()
	spark.polygon = PackedVector2Array([
		Vector2(-3.5, -3.5), Vector2(3.5, -3.5), Vector2(3.5, 3.5), Vector2(-3.5, 3.5)
	])
	spark.color = color_a if randf() < 0.5 else color_b
	spark.z_index = 16
	parent_node.add_child(spark)
	spark.global_position = start_pos

	var tw := spark.create_tween().set_parallel(true)
	tw.tween_property(spark, "global_position", global_position, 0.22).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tw.tween_property(spark, "scale", Vector2.ZERO, 0.22)
	tw.chain().tween_callback(func() -> void:
		if is_instance_valid(spark):
			spark.queue_free()
	)


func _shake_camera(intensity: float, duration: float) -> void:
	var cam: Camera2D = null
	if _patch != null and is_instance_valid(_patch):
		cam = _patch.get_node_or_null("Camera2D") as Camera2D
	if cam == null:
		cam = get_viewport().get_camera_2d()
	if cam == null:
		return

	var steps: int = 6
	var step_time: float = maxf(duration / float(steps), 0.01)
	var tw := cam.create_tween()
	for i in steps:
		var decay: float = 1.0 - float(i) / float(steps)
		var off := Vector2(randf_range(-intensity, intensity), randf_range(-intensity, intensity)) * decay
		tw.tween_property(cam, "offset", off, step_time)
	tw.tween_property(cam, "offset", Vector2.ZERO, 0.04)


func _spawn_glitch_burst(origin: Vector2, color_a: Color, color_b: Color, count: int) -> void:
	var parent_node: Node = get_parent()
	if parent_node == null or count <= 0:
		return

	for i in count:
		var ang: float = TAU * float(i) / float(count) + randf_range(-0.25, 0.25)
		var dist: float = randf_range(34.0, 96.0)
		var life: float = randf_range(0.28, 0.48)
		var half: float = randf_range(3.5, 7.0)

		var shard := Polygon2D.new()
		shard.polygon = PackedVector2Array([
			Vector2(-half, -half), Vector2(half, -half),
			Vector2(half, half), Vector2(-half, half)
		])
		shard.color = color_a if i % 2 == 0 else color_b
		shard.z_index = 18
		parent_node.add_child(shard)
		shard.global_position = origin

		var target: Vector2 = origin + Vector2(cos(ang), sin(ang)) * dist
		var tw := shard.create_tween().set_parallel(true)
		tw.tween_property(shard, "global_position", target, life).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		tw.tween_property(shard, "rotation", randf_range(-PI, PI), life)
		tw.tween_property(shard, "scale", Vector2.ZERO, life)
		tw.tween_property(shard, "modulate:a", 0.0, life)
		tw.chain().tween_callback(func() -> void:
			if is_instance_valid(shard):
				shard.queue_free()
		)

	if count >= 14:
		var tag_count: int = 3 if count >= 20 else 2
		for i in tag_count:
			var tag := Label.new()
			tag.text = GLITCH_TOKENS[(randi() + i) % GLITCH_TOKENS.size()]
			tag.z_index = 22
			tag.add_theme_font_size_override("font_size", 13)
			tag.add_theme_color_override("font_color", color_b if i % 2 == 0 else color_a)
			tag.add_theme_color_override("font_outline_color", Color(0.04, 0.03, 0.08, 0.92))
			tag.add_theme_constant_override("outline_size", 3)
			parent_node.add_child(tag)
			tag.global_position = origin + Vector2(randf_range(-42.0, 26.0), randf_range(-48.0, -14.0))

			var tag_tw := tag.create_tween().set_parallel(true)
			tag_tw.tween_property(tag, "global_position:y", tag.global_position.y - randf_range(26.0, 44.0), 0.55)
			tag_tw.tween_property(tag, "modulate:a", 0.0, 0.55)
			tag_tw.chain().tween_callback(func() -> void:
				if is_instance_valid(tag):
					tag.queue_free()
			)


func _spawn_callout(text: String, color: Color) -> void:
	_spawn_callout_at(global_position + Vector2(-140.0, -96.0), text, color)


func _spawn_callout_at(world_pos: Vector2, text: String, color: Color) -> void:
	var parent_node: Node = get_parent()
	if parent_node == null:
		return

	var lbl := Label.new()
	lbl.text = text
	lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lbl.custom_minimum_size = Vector2(280.0, 0.0)
	lbl.size = Vector2(280.0, 26.0)
	lbl.z_index = 25
	lbl.add_theme_font_size_override("font_size", 20 if text.length() <= 5 else 15)
	lbl.add_theme_color_override("font_color", color)
	lbl.add_theme_color_override("font_outline_color", Color(0.04, 0.03, 0.08, 0.95))
	lbl.add_theme_constant_override("outline_size", 4)
	parent_node.add_child(lbl)
	lbl.global_position = world_pos

	var life: float = 0.52 if text.length() <= 7 else 1.05
	var tw := lbl.create_tween().set_parallel(true)
	tw.tween_property(lbl, "global_position:y", lbl.global_position.y - 30.0, life).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tw.tween_property(lbl, "modulate:a", 0.0, life * 0.45).set_delay(life * 0.55)
	tw.chain().tween_callback(func() -> void:
		if is_instance_valid(lbl):
			lbl.queue_free()
	)


func _spawn_damage_number(dmg: int, is_crit: bool) -> void:
	var parent_node: Node = get_parent()
	if parent_node == null:
		return

	var lbl := Label.new()
	lbl.text = "%d%s" % [dmg, "!" if is_crit else ""]
	lbl.z_index = 26
	lbl.add_theme_font_size_override("font_size", 21 if is_crit else 16)
	lbl.add_theme_color_override("font_color", Color("#FFE14D") if is_crit else Color.WHITE)
	lbl.add_theme_color_override("font_outline_color", Color(0.05, 0.03, 0.08, 0.95))
	lbl.add_theme_constant_override("outline_size", 4)
	parent_node.add_child(lbl)
	lbl.global_position = global_position + Vector2(randf_range(-16.0, 16.0), -68.0)

	var tw := lbl.create_tween().set_parallel(true)
	tw.tween_property(lbl, "global_position:y", lbl.global_position.y - 34.0, 0.48).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tw.tween_property(lbl, "modulate:a", 0.0, 0.48)
	tw.chain().tween_callback(func() -> void:
		if is_instance_valid(lbl):
			lbl.queue_free()
	)


func _spawn_afterimage() -> void:
	var parent_node: Node = get_parent()
	if parent_node == null or sprite.sprite_frames == null:
		return
	if not sprite.sprite_frames.has_animation(sprite.animation):
		return
	var tex: Texture2D = sprite.sprite_frames.get_frame_texture(sprite.animation, sprite.frame)
	if tex == null:
		return

	var ghost := Sprite2D.new()
	ghost.texture = tex
	ghost.flip_h = sprite.flip_h
	ghost.scale = sprite.scale
	ghost.texture_filter = sprite.texture_filter
	ghost.z_index = z_index - 1
	ghost.modulate = Color(0.66, 0.33, 0.97, 0.58) if phase == 2 else Color(1.0, 0.24, 0.43, 0.52)
	parent_node.add_child(ghost)
	ghost.global_position = sprite.global_position

	var tw := ghost.create_tween()
	tw.tween_property(ghost, "modulate:a", 0.0, 0.22)
	tw.tween_callback(func() -> void:
		if is_instance_valid(ghost):
			ghost.queue_free()
	)


func _drop_victory_bits() -> void:
	var parent_node: Node = get_parent()
	if parent_node == null or bits_dropped <= 0:
		return

	var bit_scene: PackedScene = load(BIT_SCENE_PATH) as PackedScene if ResourceLoader.exists(BIT_SCENE_PATH) else null
	var origin: Vector2 = global_position + Vector2(0.0, 18.0)

	for i in bits_dropped:
		var spread: float = (float(i) - float(bits_dropped - 1) * 0.5) * 28.0 + randf_range(-8.0, 8.0)
		call_deferred("_spawn_dropped_bit", parent_node, bit_scene, origin, spread)


func _spawn_dropped_bit(parent_node: Node, bit_scene: PackedScene, origin: Vector2, spread: float) -> void:
	if not is_instance_valid(parent_node):
		return

	var bit: Area2D = null
	if bit_scene != null:
		bit = bit_scene.instantiate() as Area2D
	else:
		bit = Area2D.new()
		var bit_script := load("res://Items/Bit.gd") as Script
		if bit_script != null:
			bit.set_script(bit_script)

	if bit == null:
		return

	parent_node.add_child(bit)
	bit.global_position = origin
	if bit.has_method("launch_drop"):
		bit.launch_drop(spread)


func _clear_all_projectiles() -> void:
	var tree := get_tree()
	if tree == null:
		return
	for group_name in ["boss_projectile", "enemy_projectile"]:
		for proj in tree.get_nodes_in_group(group_name):
			if not is_instance_valid(proj) or proj.is_queued_for_deletion():
				continue
			if proj is CanvasItem:
				(proj as CanvasItem).visible = false
			if proj is Area2D:
				var area := proj as Area2D
				area.set_deferred("monitoring", false)
				area.set_deferred("monitorable", false)
				area.set_deferred("collision_layer", 0)
				area.set_deferred("collision_mask", 0)
			proj.process_mode = Node.PROCESS_MODE_DISABLED
			proj.queue_free()


func _mark_phase2_guards_for_full_heal() -> void:
	if get_tree() == null:
		return
	for node in get_tree().get_nodes_in_group("enemy"):
		if node == self or not is_instance_valid(node) or node.is_queued_for_deletion():
			continue
		if bool(node.get("is_dead")):
			continue
		if "drop_health_on_death" in node:
			node.set("drop_health_on_death", true)
		if "health_drop_full_hp" in node:
			node.set("health_drop_full_hp", 1)
