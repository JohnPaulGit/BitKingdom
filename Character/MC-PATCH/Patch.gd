extends CharacterBody2D

# ==============================================================================
# 1. SIGNALS (Messages sent out to UI / sound / enemies)
# ==============================================================================
signal health_changed(current_hp: int, max_hp: int)
signal coins_changed(amount: int)
signal skill_used(skill_name: String, cooldown_seconds: float)
signal skills_unlocked_changed(has_bolt: bool, has_nova: bool)
signal drop_in_landed
signal died


# ==============================================================================
# 2. TUNABLE SETTINGS (Change these here OR in Godot's Inspector panel)
# ==============================================================================
@export_group("Movement")
@export var move_speed: float = 260.0
@export var jump_velocity: float = -460.0
@export var double_jump_velocity: float = -435.0
@export var max_jumps: int = 2
@export var ground_friction: float = 2000.0

@export_group("Dash (Shift)")
@export var dash_speed: float = 640.0
@export var dash_duration: float = 0.42
@export var dash_cooldown: float = 0.42
@export var dash_cancel_min_time: float = 0.06
@export var dash_cancel_invuln_cap: float = 0.16

@export_group("Skill 1 - Cursor Slash (J)")
@export var slash_min_damage: int = 1
@export var slash_max_damage: int = 3
@export var slash_cooldown: float = 0.32
@export var slash_reach: float = 70.0
@export var slash_radius: float = 96.0
@export var slash_visible_time: float = 0.22

@export_group("Skill 2 - Data Bolt (K)")
@export var bolt_min_damage: int = 1
@export var bolt_max_damage: int = 2
@export var bolt_cooldown: float = 1.85
@export var bolt_speed: float = 580.0
@export var bolt_range: float = 380.0
@export var bolt_homing_range: float = 360.0
@export var bolt_turn_rate: float = 10.0
@export var bolt_max_active: int = 2

@export_group("Ultimate - Debug Nova (L)")
@export var nova_min_damage: int = 5
@export var nova_max_damage: int = 8
@export var nova_cooldown: float = 9.00
@export var nova_radius: float = 235.0
@export var nova_visible_time: float = 0.42

@export_group("Health")
@export var max_hp: int = 3
@export var invuln_time: float = 0.85

@export_group("Debug")
@export var print_debug_logs: bool = true


# ==============================================================================
# 3. NODE REFERENCES & LIVE STATE (Read-only tracking while the game runs)
# ==============================================================================
@onready var sprite: AnimatedSprite2D = $AnimatedSprite2D

const DASH_ANIM_BASE_SECONDS: float = 5.8 / 18.0 # Exact duration of Dash in Patch.tscn

var gravity: float = ProjectSettings.get_setting("physics/2d/default_gravity")
var hp: int = max_hp
var coins: int = 0
var facing: int = 1 # 1 = right, -1 = left

var _active_bolts: Array[Dictionary] = []
var has_data_bolt: bool = false
var has_debug_nova: bool = false

var is_dashing: bool = false
var is_hurt: bool = false
var is_dead: bool = false
var is_dropping_in: bool = false
var controls_locked: bool = false

var dash_timer: float = 0.0
var dash_cd_timer: float = 0.0
var slash_cd_timer: float = 0.0
var bolt_cd_timer: float = 0.0
var nova_cd_timer: float = 0.0
var hurt_timer: float = 0.0
var invuln_timer: float = 0.0

var _jumps_remaining: int = 2
var _dash_afterimage_timer: float = 0.0
var _invuln_from_dash: bool = false
var _drop_in_failsafe: float = 0.0
var _drop_target_y: float = 0.0
var _drop_camera: Camera2D = null
var _landing_pose_timer: float = 0.0
var _scale_tween: Tween = null
var _was_on_floor: bool = true
var _pending_bonus_popup: int = 0


# ==============================================================================
# 4. BUILT-IN GODOT LOOP (Runs automatically)
# ==============================================================================
func _ready() -> void:
	add_to_group("player")
	_jumps_remaining = max_jumps
	sprite.animation_finished.connect(_on_animation_finished)
	sprite.play(&"Idle")
	_fit_camera_to_terrain()

	var game_state := get_node_or_null("/root/GameState")
	if game_state != null:
		if game_state.has_method("apply_to_patch"):
			game_state.apply_to_patch(self, true)
		else:
			hp = max_hp

		if game_state.has_method("consume_menu_bonus_bits"):
			var bonus: int = game_state.consume_menu_bonus_bits()
			if bonus > 0:
				_pending_bonus_popup = bonus
				add_coins(bonus)

		if game_state.has_method("consume_level_drop_in") and game_state.consume_level_drop_in():
			call_deferred("start_drop_in")
		elif _pending_bonus_popup > 0:
			call_deferred("_show_bonus_arrival_popup")
	else:
		hp = max_hp

	health_changed.emit(hp, max_hp)
	coins_changed.emit(coins)
	skills_unlocked_changed.emit(has_data_bolt, has_debug_nova)


func _physics_process(delta: float) -> void:
	_tick_timers(delta)
	_update_active_bolts(delta)

	if is_dead:
		velocity.x = move_toward(velocity.x, 0.0, ground_friction * delta)
		_apply_gravity(delta)
		move_and_slide()
		return
	if controls_locked:
		velocity.x = move_toward(velocity.x, 0.0, ground_friction * delta)
		_apply_gravity(delta)
		move_and_slide()
		_update_animation()
		return
	if is_dropping_in:
		_drop_in_failsafe -= delta
		_apply_gravity(delta)
		move_and_slide()
		if _drop_camera != null and is_instance_valid(_drop_camera):
			_drop_camera.offset.y = max(_drop_target_y - position.y, 0.0)
		_update_animation()
		if is_on_floor() or _drop_in_failsafe <= 0.0:
			_finish_drop_in()
		return

	if is_on_floor() and not _was_on_floor:
		AudioManager.play_sfx("land", -3.0, 1.0, 0.08)
	_was_on_floor = is_on_floor()

	if is_on_floor():
		_jumps_remaining = max_jumps
	elif _jumps_remaining == max_jumps:
		# Walked off a ledge without jumping: keep 1 mid-air jump
		_jumps_remaining = max(max_jumps - 1, 0)

	if is_hurt:
		velocity.x = move_toward(velocity.x, 0.0, 700.0 * delta)
		_apply_gravity(delta)
	elif is_dashing:
		if _try_dash_cancel_attack():
			_apply_gravity(delta)
		else:
			velocity.x = facing * dash_speed
			velocity.y = 0.0
			_dash_afterimage_timer -= delta
			if _dash_afterimage_timer <= 0.0:
				_dash_afterimage_timer = 0.055
				_spawn_dash_afterimage()
	else:
		_handle_movement(delta)
		_handle_skills()
		_apply_gravity(delta)

	move_and_slide()

	_slash_pose_timer = max(_slash_pose_timer - delta, 0.0)
	_landing_pose_timer = max(_landing_pose_timer - delta, 0.0)
	if _slash_pose_timer <= 0.0 and _landing_pose_timer <= 0.0:
		sprite.scale = Vector2(0.25, 0.25)

	_update_animation()


# ==============================================================================
# 5. CONTROLS (Event-queued so taps never drop on high-Hz screens)
# ==============================================================================
var _jump_queued: bool = false
var _dash_queued: bool = false
var _slash_queued: bool = false
var _bolt_queued: bool = false
var _nova_queued: bool = false


func _unhandled_input(event: InputEvent) -> void:
	if is_dropping_in or is_dead or controls_locked:
		return

	if event.is_action_pressed("jump") and not event.is_echo():
		_jump_queued = true
	if event.is_action_pressed("dash") and not event.is_echo():
		_dash_queued = true
	if event.is_action_pressed("skill_slash") and not event.is_echo():
		_slash_queued = true
	if event.is_action_pressed("skill_bolt") and not event.is_echo():
		_bolt_queued = true
	if event.is_action_pressed("skill_nova") and not event.is_echo():
		_nova_queued = true

func _handle_movement(delta: float) -> void:
	var dir: float = Input.get_axis("move_left", "move_right")
	if dir != 0.0:
		facing = 1 if dir > 0.0 else -1
		sprite.flip_h = facing < 0
		velocity.x = dir * move_speed
	else:
		velocity.x = move_toward(velocity.x, 0.0, ground_friction * delta)

	if _jump_queued:
		_jump_queued = false
		if is_on_floor():
			velocity.y = jump_velocity
			_jumps_remaining = max(max_jumps - 1, 0)
			AudioManager.play_sfx("jump", -2.0)
		elif _jumps_remaining > 0:
			_perform_double_jump()

	if _dash_queued:
		_dash_queued = false
		if dash_cd_timer <= 0.0:
			_start_dash()


func _handle_skills() -> void:
	if _slash_queued:
		_slash_queued = false
		if slash_cd_timer <= 0.0:
			_cast_cursor_slash()

	if _bolt_queued:
		_bolt_queued = false
		if has_data_bolt and bolt_cd_timer <= 0.0:
			_cast_data_bolt()

	if _nova_queued:
		_nova_queued = false
		if has_debug_nova and nova_cd_timer <= 0.0:
			_cast_debug_nova()


func unlock_skill(skill_id: String) -> void:
	match skill_id:
		"data_bolt":
			has_data_bolt = true
			bolt_cd_timer = 0.0
		"debug_nova":
			has_debug_nova = true
			nova_cd_timer = 0.0
	skills_unlocked_changed.emit(has_data_bolt, has_debug_nova)


# ==============================================================================
# 6. ACTIONS & SKILLS (Double Jump, Dash, Slash [J], Data Bolt [K], Nova [L])
# ==============================================================================
const PATCH_TOKENS: Array[String] = ["0", "1", "01", "10", "11", "0x1", "FIX"]

var _slash_pose_timer: float = 0.0
var _last_slash_style: int = -1


func _kill_scale_tween() -> void:
	if _scale_tween != null and _scale_tween.is_valid():
		_scale_tween.kill()
		_scale_tween = null


func _perform_double_jump() -> void:
	_jumps_remaining = max(_jumps_remaining - 1, 0)
	velocity.y = double_jump_velocity
	AudioManager.play_sfx("double_jump", -1.5)
	_kill_scale_tween()
	_landing_pose_timer = 0.13
	sprite.scale = Vector2(0.22, 0.285)
	_scale_tween = create_tween()
	_scale_tween.tween_property(sprite, "scale", Vector2(0.25, 0.25), 0.13)\
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)

	_spawn_double_jump_fx()
	_log("Double Jump")


func _spawn_double_jump_fx() -> void:
	var parent_node := get_parent()
	if parent_node == null:
		return

	var foot_pos: Vector2 = global_position + Vector2(0.0, 32.0)

	var ring := Polygon2D.new()
	var pts := PackedVector2Array()
	for i in 12:
		var ang: float = TAU * float(i) / 12.0
		pts.append(Vector2(cos(ang) * 26.0, sin(ang) * 8.0))
	ring.polygon = pts
	ring.color = Color("#7CF5FF", 0.72)
	ring.global_position = foot_pos
	ring.scale = Vector2(0.45, 0.45)
	parent_node.add_child(ring)

	var ring_tw := ring.create_tween().set_parallel(true)
	ring_tw.tween_property(ring, "scale", Vector2(1.35, 1.1), 0.22).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	ring_tw.tween_property(ring, "modulate:a", 0.0, 0.22)
	ring_tw.chain().tween_callback(ring.queue_free)

	for i in 5:
		var side: float = -1.0 if i < 2 else (1.0 if i > 2 else 0.0)
		var drift := Vector2(side * randf_range(26.0, 56.0), randf_range(12.0, 34.0))
		_spawn_code_particle(foot_pos + Vector2(randf_range(-10.0, 10.0), 0.0), drift, i == 2)


func _start_dash() -> void:
	is_dashing = true
	AudioManager.play_sfx("dash", -1.5)
	_jump_queued = false
	dash_timer = dash_duration
	dash_cd_timer = dash_cooldown
	_dash_afterimage_timer = 0.0
	velocity.y = 0.0

	var dash_iframes: float = dash_duration * 0.80
	if dash_iframes > invuln_timer:
		invuln_timer = dash_iframes
		_invuln_from_dash = true

	sprite.speed_scale = clamp(DASH_ANIM_BASE_SECONDS / max(dash_duration, 0.05), 0.35, 2.0)
	sprite.play("Dash")
	_log("Dash")


func _try_dash_cancel_attack() -> bool:
	var elapsed: float = dash_duration - dash_timer
	if elapsed < dash_cancel_min_time:
		return false

	var can_slash: bool = _slash_queued and slash_cd_timer <= 0.0
	var can_bolt: bool = _bolt_queued and has_data_bolt and bolt_cd_timer <= 0.0
	var can_nova: bool = _nova_queued and has_debug_nova and nova_cd_timer <= 0.0

	if not (can_slash or can_bolt or can_nova):
		_slash_queued = false
		_bolt_queued = false
		_nova_queued = false
		return false

	# Cancel dash, keep full cooldown so it cannot be spammed
	is_dashing = false
	AudioManager.play_sfx("dash_cancel", -1.0)
	dash_timer = 0.0
	dash_cd_timer = maxf(dash_cd_timer, dash_cooldown)
	sprite.speed_scale = 1.0
	_spawn_dash_afterimage()

	# Preserve remaining dash immunity up to a balanced cap (without trimming hurt i-frames)
	if _invuln_from_dash and invuln_timer > 0.0:
		invuln_timer = minf(invuln_timer, dash_cancel_invuln_cap)

	# Allow turning on cancel for dash-through back-slashes
	var input_dir: float = Input.get_axis("move_left", "move_right")
	if input_dir != 0.0:
		facing = 1 if input_dir > 0.0 else -1
		sprite.flip_h = facing < 0
	velocity.x = facing * move_speed * 0.85

	for i in 3:
		_spawn_code_particle(
			global_position + Vector2(-facing * 12.0, randf_range(-16.0, 12.0)),
			Vector2(-facing * randf_range(35.0, 75.0), randf_range(-20.0, 20.0)),
			false
		)

	_handle_skills()
	return true


func _spawn_dash_afterimage() -> void:
	var parent_node := get_parent()
	if parent_node == null or sprite.sprite_frames == null:
		return
	if not sprite.sprite_frames.has_animation(sprite.animation):
		return
	var ghost := Sprite2D.new()
	ghost.texture = sprite.sprite_frames.get_frame_texture(sprite.animation, sprite.frame)
	ghost.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	ghost.flip_h = sprite.flip_h
	ghost.scale = sprite.scale
	ghost.global_position = sprite.global_position
	ghost.modulate = Color("#7CF5FF", 0.45)
	ghost.z_index = z_index - 1
	parent_node.add_child(ghost)

	var tw := ghost.create_tween()
	tw.tween_property(ghost, "modulate:a", 0.0, 0.20)
	tw.tween_callback(ghost.queue_free)


func _cast_cursor_slash() -> void:
	slash_cd_timer = slash_cooldown
	var dmg: int = randi_range(slash_min_damage, slash_max_damage)
	var is_crit: bool = dmg == slash_max_damage
	skill_used.emit("Cursor Slash", slash_cooldown)
	_log("Skill 1: Cursor Slash (damage=%d)" % dmg)

	var style: int = randi() % 4
	if style == _last_slash_style:
		style = (style + 1) % 4
	_last_slash_style = style

	_kill_scale_tween()
	_landing_pose_timer = 0.0
	_slash_pose_timer = 0.14
	velocity.x += facing * (150.0 if style == 2 else 110.0)

	var main_color: Color = Color("#FFC93C") if is_crit else Color("#7CF5FF")
	var accent_color := Color(1.0, 1.0, 1.0, 0.92)

	match style:
		0:
			AudioManager.play_sfx("slash_crescent", -1.0, 0.94, 0.04)
			sprite.scale = Vector2(0.275, 0.225)
			_spawn_crescent_swing(-0.56, 0.56, 1.04, main_color, accent_color, dmg, is_crit)
		1:
			AudioManager.play_sfx("slash_crescent", -1.0, 1.08, 0.04)
			sprite.scale = Vector2(0.225, 0.275)
			_spawn_crescent_swing(0.56, -0.56, 1.08, main_color, accent_color, dmg, is_crit)
		2:
			AudioManager.play_sfx("slash_thrust", -1.0, 1.0, 0.04)
			sprite.scale = Vector2(0.29, 0.21)
			_spawn_thrust_dart(main_color, accent_color, dmg, is_crit)
		3:
			AudioManager.play_sfx("slash_cross", -1.0, 1.0, 0.03)
			sprite.scale = Vector2(0.27, 0.23)
			_spawn_cross_patch(main_color, accent_color, dmg, is_crit)

	if is_crit:
		AudioManager.play_sfx("slash_crit", -4.0, 1.0, 0.03)


func _spawn_crescent_swing(
	start_angle: float,
	end_angle: float,
	radius_mult: float,
	main_color: Color,
	core_color: Color,
	dmg: int,
	is_crit: bool
) -> void:
	var r: float = slash_radius * radius_mult
	var outer_pts := _build_crescent(r, 0.50, facing)
	var inner_pts := _build_crescent(r * 0.94, 0.74, facing)
	var hit_pts := _build_crescent_hitbox(r, facing)

	# Solid filled sweep hitbox starts behind Patch's center (no point-blank dead zone)
	var hitbox := _create_attack_area(Vector2(slash_reach * 0.45 * facing, -4.0), hit_pts, dmg, is_crit)
	hitbox.rotation = start_angle * facing

	var outer_vis := Polygon2D.new()
	outer_vis.polygon = outer_pts
	outer_vis.color = main_color
	hitbox.add_child(outer_vis)

	var core_vis := Polygon2D.new()
	core_vis.polygon = inner_pts
	core_vis.color = core_color
	hitbox.add_child(core_vis)

	add_child(hitbox)

	var tween := create_tween().set_parallel(true)
	tween.tween_property(hitbox, "rotation", end_angle * facing, slash_visible_time)
	tween.tween_property(outer_vis, "modulate:a", 0.0, slash_visible_time)
	tween.tween_property(core_vis, "modulate:a", 0.0, slash_visible_time * 0.85)
	tween.chain().tween_callback(hitbox.queue_free)

	_spawn_patch_code_trail(hitbox.position, r, is_crit)


func _spawn_thrust_dart(main_color: Color, core_color: Color, dmg: int, is_crit: bool) -> void:
	var length: float = slash_radius * 1.55
	var dart := PackedVector2Array([
		Vector2(0.0, -24.0),
		Vector2(length * facing, 0.0),
		Vector2(0.0, 24.0),
		Vector2(20.0 * facing, 0.0),
	])
	var inner_dart := PackedVector2Array([
		Vector2(10.0 * facing, -10.0),
		Vector2((length - 12.0) * facing, 0.0),
		Vector2(10.0 * facing, 10.0),
	])
	# Solid lunge hitbox reaches behind Patch's center and down to floor level for low bugs
	var hit_pts := PackedVector2Array([
		Vector2(-46.0 * facing, -26.0),
		Vector2(length * facing, -14.0),
		Vector2(length * facing, 38.0),
		Vector2(-46.0 * facing, 38.0),
	])

	var hitbox := _create_attack_area(Vector2(22.0 * facing, -4.0), hit_pts, dmg, is_crit)

	var outer_vis := Polygon2D.new()
	outer_vis.polygon = dart
	outer_vis.color = main_color
	hitbox.add_child(outer_vis)

	var core_vis := Polygon2D.new()
	core_vis.polygon = inner_dart
	core_vis.color = core_color
	hitbox.add_child(core_vis)

	add_child(hitbox)

	var tween := create_tween().set_parallel(true)
	tween.tween_property(hitbox, "position:x", hitbox.position.x + 34.0 * facing, slash_visible_time)
	tween.tween_property(outer_vis, "modulate:a", 0.0, slash_visible_time)
	tween.tween_property(core_vis, "modulate:a", 0.0, slash_visible_time * 0.8)
	tween.chain().tween_callback(hitbox.queue_free)

	for i in 6:
		var offset_x: float = (30.0 + float(i) * 22.0) * facing
		var spawn_pos: Vector2 = global_position + Vector2(offset_x, randf_range(-18.0, 10.0))
		_spawn_code_particle(spawn_pos, Vector2(facing * 50.0, randf_range(-18.0, 18.0)), is_crit)


func _spawn_cross_patch(main_color: Color, core_color: Color, dmg: int, is_crit: bool) -> void:
	var half: float = slash_radius * 0.96
	# Full-scale hitbox from frame 0 covering behind Patch through the arched X tips
	var box_pts := PackedVector2Array([
		Vector2(-68.0 * facing, -half * 0.88),
		Vector2((half + 24.0) * facing, -half * 0.88),
		Vector2((half + 24.0) * facing, half * 0.88),
		Vector2(-68.0 * facing, half * 0.88),
	])
	var hitbox := _create_attack_area(Vector2(slash_reach * 0.62 * facing, -4.0), box_pts, dmg, is_crit)

	# Visual container flipped by facing so both arched blades always bow forward
	var visuals := Node2D.new()
	visuals.scale = Vector2(float(facing), 1.0)
	hitbox.add_child(visuals)

	var blade_configs: Array[Dictionary] = [
		{"angle": 38.0, "curve": -26.0, "delay": 0.0, "sweep": -10.0},
		{"angle": -38.0, "curve": 26.0, "delay": 0.04, "sweep": 10.0},
	]

	for cfg in blade_configs:
		var slash_node := Node2D.new()
		var base_deg: float = float(cfg["angle"])
		var curve: float = float(cfg["curve"])
		var delay: float = float(cfg["delay"])
		var sweep: float = float(cfg["sweep"])

		slash_node.rotation_degrees = base_deg + sweep
		slash_node.scale = Vector2(0.45, 0.72)

		var outer := Polygon2D.new()
		outer.polygon = _build_arched_blade(half, curve, 13.5)
		outer.color = main_color
		slash_node.add_child(outer)

		var core := Polygon2D.new()
		core.polygon = _build_arched_blade(half * 0.86, curve * 0.92, 5.5)
		core.color = core_color
		slash_node.add_child(core)

		visuals.add_child(slash_node)

		var stw := slash_node.create_tween().set_parallel(true)
		stw.tween_property(slash_node, "scale", Vector2(1.06, 1.0), slash_visible_time * 0.42).set_delay(delay).set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)
		stw.tween_property(slash_node, "rotation_degrees", base_deg - sweep * 0.45, slash_visible_time * 0.55).set_delay(delay).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		stw.tween_property(slash_node, "modulate:a", 0.0, slash_visible_time * 0.78).set_delay(delay + slash_visible_time * 0.25)

	# Center impact star where the two curved slashes intersect
	var spark := Polygon2D.new()
	spark.position = Vector2(22.0, 0.0)
	spark.polygon = PackedVector2Array([
		Vector2(0, -18), Vector2(6, -5), Vector2(22, 0), Vector2(6, 5),
		Vector2(0, 18), Vector2(-6, 5), Vector2(-22, 0), Vector2(-6, -5),
	])
	spark.color = core_color
	spark.scale = Vector2(0.3, 0.3)
	visuals.add_child(spark)

	add_child(hitbox)

	var tween := create_tween().set_parallel(true)
	tween.tween_property(spark, "scale", Vector2(1.15, 1.15), slash_visible_time * 0.45).set_delay(0.03).set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)
	tween.tween_property(spark, "modulate:a", 0.0, slash_visible_time * 0.85).set_delay(0.05)
	tween.chain().tween_callback(hitbox.queue_free)

	_spawn_patch_code_trail(hitbox.position, slash_radius * 1.0, is_crit)


func _create_attack_area(offset: Vector2, points: PackedVector2Array, dmg: int, is_crit: bool) -> Area2D:
	var hitbox := Area2D.new()
	hitbox.position = offset
	hitbox.set_meta("damage", dmg)
	hitbox.set_meta("is_crit", is_crit)
	hitbox.set_meta("knockback_dir", facing)
	hitbox.add_to_group("player_attack")

	var collider := CollisionPolygon2D.new()
	collider.polygon = points
	hitbox.add_child(collider)
	return hitbox


func _cast_data_bolt() -> void:
	bolt_cd_timer = bolt_cooldown
	var dmg: int = randi_range(bolt_min_damage, bolt_max_damage)
	var is_crit: bool = dmg == bolt_max_damage
	skill_used.emit("Data Bolt", bolt_cooldown)
	AudioManager.play_sfx("bolt_fire", -1.5)
	_log("Skill 2: Data Bolt (damage=%d)" % dmg)

	_kill_scale_tween()
	_landing_pose_timer = 0.0
	_slash_pose_timer = 0.12
	sprite.scale = Vector2(0.285, 0.215)
	velocity.x -= facing * 55.0

	var parent_node := get_parent()
	if parent_node == null:
		return

	# Enforce active bolt cap (despawn oldest if over limit)
	while _active_bolts.size() >= max(bolt_max_active, 1):
		var oldest: Dictionary = _active_bolts.pop_front()
		var old_bolt: Variant = oldest.get("node")
		if is_instance_valid(old_bolt):
			(old_bolt as Node).queue_free()

	var dir_sign: int = facing
	var origin: Vector2 = global_position + Vector2(dir_sign * 22.0, -6.0)
	var init_dir := Vector2(float(dir_sign), 0.0)
	var target: Area2D = _find_homing_target(origin, init_dir)
	if _is_valid_homing_target(target):
		var to_t: Vector2 = target.global_position - origin
		if to_t.length_squared() > 16.0:
			var blended: Vector2 = init_dir.lerp(to_t.normalized(), 0.45)
			if blended.length_squared() > 0.001:
				init_dir = blended.normalized()

	var bolt := Area2D.new()
	bolt.set_meta("damage", dmg)
	bolt.set_meta("is_crit", is_crit)
	bolt.set_meta("knockback_dir", 1 if init_dir.x >= 0.0 else -1)
	bolt.add_to_group("player_attack")

	var col := CollisionShape2D.new()
	var rect := RectangleShape2D.new()
	rect.size = Vector2(40.0, 26.0)
	col.shape = rect
	bolt.add_child(col)

	var main_col: Color = Color("#FFC93C") if is_crit else Color("#2EC4B6")
	var glow := Polygon2D.new()
	glow.polygon = PackedVector2Array([
		Vector2(-24.0, -9.0),
		Vector2(22.0, 0.0),
		Vector2(-24.0, 9.0),
		Vector2(-12.0, 0.0),
	])
	glow.color = main_col
	bolt.add_child(glow)

	var core := Polygon2D.new()
	core.polygon = PackedVector2Array([
		Vector2(-12.0, -4.0),
		Vector2(16.0, 0.0),
		Vector2(-12.0, 4.0),
	])
	core.color = Color("#FFFFFF")
	bolt.add_child(core)

	parent_node.add_child(bolt)
	bolt.global_position = origin
	bolt.rotation = init_dir.angle()

	for i in 4:
		var drift := Vector2(dir_sign * randf_range(30.0, 65.0), randf_range(-24.0, 24.0))
		_spawn_code_particle(origin, drift, is_crit)

	var state := {"impacted": false, "despawn_timer": 0.0}

	bolt.area_entered.connect(func(area: Area2D) -> void:
		if state["impacted"] or not is_instance_valid(bolt) or not is_instance_valid(area):
			return
		if area.get_parent() == self:
			return
		if area.is_in_group("breakable_crate"):
			for i in 4:
				var ang: float = TAU * float(i) / 4.0 + randf_range(-0.2, 0.2)
				_spawn_code_particle(bolt.global_position, Vector2(cos(ang), sin(ang)) * 38.0, is_crit)
			return
		if area.is_in_group("enemy_hurtbox") or area.name == "Hurtbox":
			var target_owner: Node = area.get_parent()
			if target_owner != null and is_instance_valid(target_owner):
				if target_owner.get("is_dead") == true:
					return
				var target_hp: Variant = target_owner.get("hp")
				if (target_hp is int or target_hp is float) and target_hp <= 0:
					return
			state["impacted"] = true
			AudioManager.play_sfx("bolt_hit", -2.0)
			state["despawn_timer"] = 0.03
			glow.visible = false
			core.visible = false
			for i in 5:
				var ang: float = TAU * float(i) / 5.0 + randf_range(-0.2, 0.2)
				_spawn_code_particle(bolt.global_position, Vector2(cos(ang), sin(ang)) * 42.0, is_crit)
	)

	_active_bolts.append({
		"node": bolt,
		"dir": init_dir,
		"target": target,
		"traveled": 0.0,
		"trail_cd": 0.04,
		"is_crit": is_crit,
		"state": state,
	})


func _update_active_bolts(delta: float) -> void:
	for i in range(_active_bolts.size() - 1, -1, -1):
		var entry: Dictionary = _active_bolts[i]
		var bolt_v: Variant = entry["node"]
		if not is_instance_valid(bolt_v):
			_active_bolts.remove_at(i)
			continue

		var bolt: Area2D = bolt_v as Area2D
		var state: Dictionary = entry["state"]

		if bool(state["impacted"]):
			state["despawn_timer"] = float(state["despawn_timer"]) - delta
			if float(state["despawn_timer"]) <= 0.0:
				bolt.queue_free()
				_active_bolts.remove_at(i)
			continue

		var traveled: float = float(entry["traveled"])
		var dir: Vector2 = entry["dir"]
		var target_v: Variant = entry["target"]
		var target: Area2D = null
		if _is_valid_homing_target(target_v):
			target = target_v as Area2D
		elif traveled < bolt_range * 0.5:
			# Only acquire a new target in the first half of flight
			target = _find_homing_target(bolt.global_position, dir)
			entry["target"] = target

		if target != null:
			var to_target: Vector2 = target.global_position - bolt.global_position
			var dist: float = to_target.length()
			if dist > bolt_homing_range * 1.15:
				entry["target"] = null
			elif dist > 2.0:
				var desired: Vector2 = to_target / dist
				var close_boost: float = 2.2 if dist < 130.0 else 1.0
				var max_turn: float = bolt_turn_rate * close_boost * delta
				var angle_diff: float = dir.angle_to(desired)
				if absf(angle_diff) <= max_turn:
					dir = desired
				else:
					dir = dir.rotated(clampf(angle_diff, -max_turn, max_turn)).normalized()
				entry["dir"] = dir

		var step_dist: float = bolt_speed * delta
		bolt.global_position += dir * step_dist
		bolt.rotation = dir.angle()
		bolt.set_meta("knockback_dir", 1 if dir.x >= 0.0 else -1)

		traveled += step_dist
		entry["traveled"] = traveled

		# Stop on solid walls/floors (ignores one-way platforms and Glitch Crates)
		if _hits_solid_terrain(bolt.global_position):
			AudioManager.play_sfx("bolt_hit", -2.0)
			for k in 4:
				var ang: float = TAU * float(k) / 4.0 + randf_range(-0.2, 0.2)
				_spawn_code_particle(bolt.global_position, Vector2(cos(ang), sin(ang)) * 34.0, bool(entry["is_crit"]))
			bolt.queue_free()
			_active_bolts.remove_at(i)
			continue

		# Fade out over the last 20% of max range, then despawn cleanly
		var ratio: float = traveled / maxf(bolt_range, 1.0)
		if ratio >= 0.8:
			bolt.modulate.a = clampf(1.0 - (ratio - 0.8) / 0.2, 0.0, 1.0)
		if traveled >= bolt_range:
			_spawn_code_particle(bolt.global_position, dir * 24.0, bool(entry["is_crit"]))
			bolt.queue_free()
			_active_bolts.remove_at(i)
			continue

		entry["trail_cd"] = float(entry["trail_cd"]) - delta
		if float(entry["trail_cd"]) <= 0.0:
			entry["trail_cd"] = 0.055
			_spawn_code_particle(bolt.global_position, -dir * 30.0 + Vector2(0.0, randf_range(-14.0, 14.0)), bool(entry["is_crit"]))


func _hits_solid_terrain(world_pos: Vector2) -> bool:
	var parent_node := get_parent()
	if parent_node == null:
		return false
	var terrain := parent_node.get_node_or_null("Terrain") as TileMapLayer
	if terrain == null:
		return false
	var cell: Vector2i = terrain.local_to_map(terrain.to_local(world_pos))
	var atlas: Vector2i = terrain.get_cell_atlas_coords(cell)
	if atlas == Vector2i(-1, -1) or atlas == Vector2i(8, 4):
		return false
	var td: TileData = terrain.get_cell_tile_data(cell)
	if td == null or td.get_collision_polygons_count(0) == 0:
		return false
	return not td.is_collision_polygon_one_way(0, 0)


func _is_valid_homing_target(area_v: Variant) -> bool:
	if area_v == null or not is_instance_valid(area_v):
		return false
	if not (area_v is Area2D):
		return false
	var area: Area2D = area_v as Area2D
	if not area.is_inside_tree() or not area.monitoring or not area.monitorable:
		return false
	var owner_node: Node = area.get_parent()
	if owner_node != null and is_instance_valid(owner_node):
		if owner_node == self:
			return false
		if owner_node.get("is_dead") == true:
			return false
		var hp_val: Variant = owner_node.get("hp")
		if (hp_val is int or hp_val is float) and hp_val <= 0:
			return false
	return true


func _find_homing_target(from_pos: Vector2, heading: Vector2) -> Area2D:
	var candidates: Array[Area2D] = []

	for n in get_tree().get_nodes_in_group("enemy_hurtbox"):
		if is_instance_valid(n) and n is Area2D and not candidates.has(n):
			candidates.append(n as Area2D)

	for enemy in get_tree().get_nodes_in_group("enemy"):
		if is_instance_valid(enemy):
			var hb := enemy.get_node_or_null("Hurtbox") as Area2D
			if hb != null and not candidates.has(hb):
				candidates.append(hb)

	for boss in get_tree().get_nodes_in_group("boss"):
		if is_instance_valid(boss):
			var hb := boss.get_node_or_null("Hurtbox") as Area2D
			if hb != null and not candidates.has(hb):
				candidates.append(hb)

	var best: Area2D = _pick_best_target(candidates, from_pos, heading)
	if best != null:
		return best

	var crates: Array[Area2D] = []
	for c in get_tree().get_nodes_in_group("breakable_crate"):
		if is_instance_valid(c) and c is Area2D:
			crates.append(c as Area2D)
	return _pick_best_target(crates, from_pos, heading)


func _pick_best_target(candidates: Array[Area2D], from_pos: Vector2, heading: Vector2) -> Area2D:
	var best: Area2D = null
	var best_score: float = INF
	var fwd: Vector2 = heading.normalized() if heading.length_squared() > 0.001 else Vector2(float(facing), 0.0)

	for area in candidates:
		if not _is_valid_homing_target(area):
			continue
		var delta_vec: Vector2 = area.global_position - from_pos
		var dist: float = delta_vec.length()
		if dist > bolt_homing_range:
			continue
		var alignment: float = fwd.dot(delta_vec / dist) if dist > 1.0 else 1.0
		# Lock onto targets in front of Patch, ignoring enemies far behind
		if alignment < 0.15 and dist > 130.0:
			continue
		var score: float = dist * (1.35 - 0.50 * alignment)
		if score < best_score:
			best_score = score
			best = area
	return best


func _cast_debug_nova() -> void:
	nova_cd_timer = nova_cooldown
	if 0.45 >= invuln_timer:
		_invuln_from_dash = false
	invuln_timer = max(invuln_timer, 0.45)
	var dmg: int = randi_range(nova_min_damage, nova_max_damage)
	var is_crit: bool = dmg >= nova_max_damage - 1
	skill_used.emit("Debug Nova", nova_cooldown)
	AudioManager.play_sfx("nova_cast", 0.0, 1.0, 0.03)
	_log("Ultimate: Debug Nova (damage=%d, radius=%.0f)" % [dmg, nova_radius])

	_kill_scale_tween()
	_landing_pose_timer = 0.0
	_slash_pose_timer = 0.22
	sprite.scale = Vector2(0.30, 0.21)
	_shake_camera(9.0, 0.28)

	var points := PackedVector2Array()
	var sides: int = 16
	for i in sides:
		var angle: float = TAU * float(i) / float(sides)
		points.append(Vector2(cos(angle), sin(angle)) * nova_radius)

	var hitbox := Area2D.new()
	hitbox.position = Vector2.ZERO
	hitbox.set_meta("damage", dmg)
	hitbox.set_meta("is_crit", is_crit)
	hitbox.set_meta("knockback_dir", facing)
	hitbox.add_to_group("player_attack")

	var collider := CollisionPolygon2D.new()
	collider.polygon = points
	hitbox.add_child(collider)

	var outer_fill := Polygon2D.new()
	outer_fill.polygon = points
	outer_fill.color = Color("#FFC93C", 0.48)
	hitbox.add_child(outer_fill)

	var inner_fill := Polygon2D.new()
	inner_fill.polygon = points
	inner_fill.scale = Vector2(0.62, 0.62)
	inner_fill.color = Color("#7CF5FF", 0.65)
	hitbox.add_child(inner_fill)

	var ring := Line2D.new()
	var ring_pts := points.duplicate()
	ring_pts.append(points[0])
	ring.points = ring_pts
	ring.width = 7.0
	ring.default_color = Color("#FFFFFF", 0.95)
	hitbox.add_child(ring)

	add_child(hitbox)

	outer_fill.scale = Vector2(0.22, 0.22)
	inner_fill.scale = Vector2(0.18, 0.18)
	ring.scale = Vector2(0.22, 0.22)

	var tween := create_tween().set_parallel(true)
	tween.tween_property(outer_fill, "scale", Vector2.ONE, nova_visible_time * 0.72).set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)
	tween.tween_property(inner_fill, "scale", Vector2(0.88, 0.88), nova_visible_time * 0.65).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tween.tween_property(ring, "scale", Vector2(1.06, 1.06), nova_visible_time * 0.82).set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)
	tween.tween_property(outer_fill, "modulate:a", 0.0, nova_visible_time).set_delay(0.08)
	tween.tween_property(inner_fill, "modulate:a", 0.0, nova_visible_time * 0.78)
	tween.tween_property(ring, "modulate:a", 0.0, nova_visible_time).set_delay(0.10)
	tween.chain().tween_callback(hitbox.queue_free)

	for i in 18:
		var ang: float = TAU * float(i) / 18.0 + randf_range(-0.12, 0.12)
		var start_pos: Vector2 = global_position + Vector2(cos(ang), sin(ang)) * 36.0
		var drift: Vector2 = Vector2(cos(ang), sin(ang)) * randf_range(120.0, nova_radius * 0.92)
		_spawn_code_particle(start_pos, drift, i % 2 == 0)


func _build_crescent(radius: float, inner_ratio: float, dir: int) -> PackedVector2Array:
	var outer_pts := PackedVector2Array()
	var inner_pts := PackedVector2Array()
	var steps: int = 10
	for i in range(steps + 1):
		var t: float = lerp(-1.25, 1.25, float(i) / float(steps))
		var v := Vector2(cos(t) * dir, sin(t))
		outer_pts.append(v * radius)
		inner_pts.append(v * (radius * inner_ratio))
	inner_pts.reverse()
	return outer_pts + inner_pts


func _build_crescent_hitbox(radius: float, dir: int) -> PackedVector2Array:
	var pts := PackedVector2Array()
	pts.append(Vector2(-52.0 * dir, -28.0))
	var steps: int = 10
	for i in range(steps + 1):
		var t: float = lerp(-1.25, 1.25, float(i) / float(steps))
		pts.append(Vector2(cos(t) * dir, sin(t)) * radius)
	pts.append(Vector2(-52.0 * dir, 42.0))
	return pts


func _build_arched_blade(half_len: float, curve: float, half_w_max: float) -> PackedVector2Array:
	var top_pts := PackedVector2Array()
	var bot_pts := PackedVector2Array()
	var steps: int = 14
	var start_tip := Vector2(-half_len, 0.0)
	var end_tip := Vector2(half_len, 0.0)

	for i in range(1, steps):
		var t: float = lerp(-1.0, 1.0, float(i) / float(steps))
		var arch: float = 1.0 - t * t
		var center := Vector2(t * half_len, curve * arch)
		var tangent := Vector2(half_len, -2.0 * curve * t).normalized()
		var normal := Vector2(-tangent.y, tangent.x)
		var w: float = half_w_max * pow(maxf(arch, 0.0), 0.72)
		top_pts.append(center + normal * w)
		bot_pts.append(center - normal * w)

	bot_pts.reverse()
	var poly := PackedVector2Array([start_tip])
	poly.append_array(top_pts)
	poly.append(end_tip)
	poly.append_array(bot_pts)
	return poly


func _spawn_patch_code_trail(local_origin: Vector2, radius: float, is_crit: bool) -> void:
	var parent_node := get_parent()
	if parent_node == null:
		return
	var world_origin: Vector2 = to_global(local_origin)
	var count: int = 10 if is_crit else 7

	for i in count:
		var angle: float = lerp(-1.1, 1.1, float(i) / float(max(count - 1, 1))) + randf_range(-0.12, 0.12)
		var dist: float = radius * randf_range(0.65, 1.12)
		var spawn_pos: Vector2 = world_origin + Vector2(cos(angle) * facing, sin(angle)) * dist
		var drift := Vector2(facing * randf_range(18.0, 42.0), randf_range(-28.0, 12.0))
		_spawn_code_particle(spawn_pos, drift, is_crit)

		if i % 2 == 0:
			var block := Polygon2D.new()
			var half: float = randf_range(3.0, 5.5)
			block.polygon = PackedVector2Array([
				Vector2(-half, -half), Vector2(half, -half),
				Vector2(half, half), Vector2(-half, half)
			])
			block.color = Color("#FFC93C") if is_crit else Color("#3A86FF")
			block.global_position = spawn_pos + Vector2(randf_range(-8.0, 8.0), randf_range(-8.0, 8.0))
			parent_node.add_child(block)

			var b_tween := block.create_tween().set_parallel(true)
			b_tween.tween_property(block, "global_position", block.global_position + drift * 1.2, 0.28)
			b_tween.tween_property(block, "scale", Vector2.ZERO, 0.28)
			b_tween.chain().tween_callback(block.queue_free)


func _spawn_code_particle(spawn_pos: Vector2, drift: Vector2, is_crit: bool) -> void:
	var parent_node := get_parent()
	if parent_node == null:
		return
	var bit_label := Label.new()
	bit_label.text = PATCH_TOKENS[randi() % PATCH_TOKENS.size()]
	bit_label.global_position = spawn_pos - Vector2(8.0, 10.0)
	bit_label.modulate = Color("#FFC93C") if (is_crit or randf() > 0.72) else Color("#7CF5FF")
	bit_label.scale = Vector2(0.85, 0.85)
	parent_node.add_child(bit_label)

	var tween := bit_label.create_tween().set_parallel(true)
	tween.tween_property(bit_label, "global_position", bit_label.global_position + drift, 0.34)
	tween.tween_property(bit_label, "modulate:a", 0.0, 0.34)
	tween.chain().tween_callback(bit_label.queue_free)


func _shake_camera(intensity: float, duration: float) -> void:
	if is_dropping_in:
		return
	var cam := get_node_or_null("Camera2D") as Camera2D
	if cam == null:
		return
	var steps: int = 6
	var step_time: float = duration / float(steps)
	var tw := create_tween()
	for i in steps:
		var decay: float = 1.0 - float(i) / float(steps)
		var off := Vector2(randf_range(-intensity, intensity), randf_range(-intensity, intensity)) * decay
		tw.tween_property(cam, "offset", off, step_time)
	tw.tween_property(cam, "offset", Vector2.ZERO, 0.04)


# ==============================================================================
# 7. SEAMLESS LEVEL DROP-IN, HEALTH, COINS & HELPERS
# ==============================================================================
func start_drop_in(
	drop_height: float = 280.0,
	horizontal_lead: float = 20.0,
	initial_fall_speed: float = 160.0
) -> void:
	is_dropping_in = true
	_drop_in_failsafe = 1.6
	_drop_target_y = position.y
	_jump_queued = false
	_dash_queued = false
	_slash_queued = false
	_bolt_queued = false
	_nova_queued = false

	facing = 1
	sprite.flip_h = false

	_drop_camera = get_node_or_null("Camera2D") as Camera2D
	if _drop_camera != null:
		_drop_camera.offset.y = drop_height
		_drop_camera.reset_smoothing()

	var g: float = max(gravity, 1.0)
	var fall_time: float = (-initial_fall_speed + sqrt(initial_fall_speed * initial_fall_speed + 2.0 * g * drop_height)) / g
	position += Vector2(-horizontal_lead, -drop_height)
	velocity = Vector2(horizontal_lead / max(fall_time, 0.1), initial_fall_speed)
	_update_animation()


func _finish_drop_in() -> void:
	is_dropping_in = false
	_jumps_remaining = max_jumps
	_jump_queued = false
	_dash_queued = false
	_slash_queued = false
	_bolt_queued = false
	_nova_queued = false
	velocity.x *= 0.2
	invuln_timer = max(invuln_timer, 0.45)

	if _drop_camera != null and is_instance_valid(_drop_camera):
		_drop_camera.offset.y = 0.0

	_kill_scale_tween()
	_landing_pose_timer = 0.15
	sprite.scale = Vector2(0.295, 0.205)
	_scale_tween = create_tween()
	_scale_tween.tween_property(sprite, "scale", Vector2(0.25, 0.25), 0.15)\
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)

	for i in 6:
		var side: float = -1.0 if i < 3 else 1.0
		var pos := global_position + Vector2(randf_range(-14.0, 14.0), 34.0)
		var drift := Vector2(side * randf_range(26.0, 58.0), randf_range(-30.0, -8.0))
		_spawn_code_particle(pos, drift, i % 2 == 0)

	if _pending_bonus_popup > 0:
		_show_bonus_arrival_popup()

	AudioManager.play_sfx("land", -1.0)
	drop_in_landed.emit()


func _show_bonus_arrival_popup() -> void:
	var parent_node := get_parent()
	if parent_node == null:
		return
	var amount: int = _pending_bonus_popup
	_pending_bonus_popup = 0
	var lbl := Label.new()
	lbl.text = "+%d MENU BONUS BIT%s!" % [amount, "S" if amount > 1 else ""]
	lbl.global_position = global_position + Vector2(-70.0, -64.0)
	lbl.modulate = Color("#FFC93C")
	lbl.add_theme_font_size_override("font_size", 15)
	parent_node.add_child(lbl)

	var tw := lbl.create_tween().set_parallel(true)
	tw.tween_property(lbl, "global_position:y", lbl.global_position.y - 38.0, 1.1)
	tw.tween_property(lbl, "modulate:a", 0.0, 1.1).set_delay(0.35)
	tw.chain().tween_callback(lbl.queue_free)


func take_damage(amount: int, knockback_dir: int = 0) -> void:
	if is_dead or is_dropping_in or controls_locked or invuln_timer > 0.0:
		return

	hp = max(hp - amount, 0)
	invuln_timer = invuln_time
	_invuln_from_dash = false
	is_dashing = false
	_kill_scale_tween()
	_slash_pose_timer = 0.0
	_landing_pose_timer = 0.0
	sprite.scale = Vector2(0.25, 0.25)
	sprite.speed_scale = 1.0
	health_changed.emit(hp, max_hp)
	_log("Took %d damage (hp=%d/%d)" % [amount, hp, max_hp])

	if hp == 0:
		is_dead = true
		sprite.play("Death")
		AudioManager.play_sfx("player_death", 0.0, 1.0, 0.02)
		died.emit()
		return

	AudioManager.play_sfx("player_hurt", -1.0)
	is_hurt = true
	hurt_timer = 0.18
	if knockback_dir != 0:
		velocity.x = knockback_dir * 220.0
	velocity.y = -180.0
	sprite.play("Hit")


func add_coins(amount: int) -> void:
	coins = max(coins + amount, 0)
	var game_state := get_node_or_null("/root/GameState")
	if game_state != null and game_state.has_method("set_coins"):
		game_state.set_coins(coins)
	coins_changed.emit(coins)
	_log("Coins: %d" % coins)


func heal(amount: int) -> void:
	if is_dead or amount <= 0:
		return
	var new_hp: int = min(hp + amount, max_hp)
	if new_hp != hp:
		hp = new_hp
		health_changed.emit(hp, max_hp)


func respawn_at(target_pos: Vector2) -> void:
	global_position = target_pos
	velocity = Vector2.ZERO
	is_dashing = false
	is_hurt = false
	hurt_timer = 0.0
	dash_timer = 0.0
	_jumps_remaining = max_jumps
	invuln_timer = max(invuln_timer, 1.1)
	_jump_queued = false
	_dash_queued = false
	_slash_queued = false
	_bolt_queued = false
	_nova_queued = false
	_kill_scale_tween()
	_slash_pose_timer = 0.0
	_landing_pose_timer = 0.0
	sprite.scale = Vector2(0.25, 0.25)
	sprite.speed_scale = 1.0
	sprite.play(&"Idle")

	var tw := create_tween()
	tw.tween_property(sprite, "modulate:a", 0.35, 0.08)
	tw.tween_property(sprite, "modulate:a", 1.0, 0.08)
	tw.tween_property(sprite, "modulate:a", 0.35, 0.08)
	tw.tween_property(sprite, "modulate:a", 1.0, 0.08)


func set_controls_locked(locked: bool) -> void:
	controls_locked = locked
	if locked:
		is_dashing = false
		sprite.speed_scale = 1.0
		_jump_queued = false
		_dash_queued = false
		_slash_queued = false
		_bolt_queued = false
		_nova_queued = false


func _tick_timers(delta: float) -> void:
	slash_cd_timer = max(slash_cd_timer - delta, 0.0)
	bolt_cd_timer = max(bolt_cd_timer - delta, 0.0)
	nova_cd_timer = max(nova_cd_timer - delta, 0.0)
	invuln_timer = max(invuln_timer - delta, 0.0)
	if invuln_timer <= 0.0:
		_invuln_from_dash = false

	if is_dashing:
		dash_timer -= delta
		if dash_timer <= 0.0:
			is_dashing = false
			sprite.speed_scale = 1.0
	else:
		dash_cd_timer = max(dash_cd_timer - delta, 0.0)

	if is_hurt:
		hurt_timer -= delta
		if hurt_timer <= 0.0:
			is_hurt = false


func _apply_gravity(delta: float) -> void:
	if not is_on_floor():
		velocity.y += gravity * delta


func _update_animation() -> void:
	if is_dashing:
		return
	if is_dead or is_hurt:
		sprite.speed_scale = 1.0
		return

	if not is_on_floor():
		if sprite.animation != &"Jump":
			sprite.play(&"Jump")
		sprite.pause()

		if velocity.y < -260.0:
			sprite.frame = 0
		elif velocity.y < -150.0:
			sprite.frame = 1
		elif velocity.y < -75.0:
			sprite.frame = 2
		elif velocity.y < 10.0:
			sprite.frame = 3
		elif velocity.y < 85.0:
			sprite.frame = 4
		elif velocity.y < 200.0:
			sprite.frame = 5
		elif velocity.y < 360.0:
			sprite.frame = 6
		else:
			sprite.frame = 7
		return

	if abs(velocity.x) > 5.0:
		sprite.speed_scale = clamp(abs(velocity.x) / move_speed, 0.75, 1.4)
		if sprite.animation != &"Run" or not sprite.is_playing():
			sprite.play(&"Run")
	else:
		sprite.speed_scale = 1.0
		if sprite.animation != &"Idle" or not sprite.is_playing():
			sprite.play(&"Idle")


func _on_animation_finished() -> void:
	if sprite.animation == "Hit":
		is_hurt = false


func _log(message: String) -> void:
	if print_debug_logs:
		print("[Patch] ", message)


# ==============================================================================
# CAMERA
# ==============================================================================
func _fit_camera_to_terrain() -> void:
	var parent_node := get_parent()
	if parent_node == null:
		return
	var cam := get_node_or_null("Camera2D") as Camera2D
	var terrain := parent_node.get_node_or_null("Terrain") as TileMapLayer
	if cam == null or terrain == null or terrain.tile_set == null:
		return

	var used: Rect2i = terrain.get_used_rect()
	if not used.has_area():
		return
	var tile_size: Vector2i = terrain.tile_set.tile_size
	cam.limit_left = used.position.x * tile_size.x
	cam.limit_top = -64
	cam.limit_right = used.end.x * tile_size.x
	cam.limit_bottom = used.end.y * tile_size.y
