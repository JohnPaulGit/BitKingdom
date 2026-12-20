extends CharacterBody2D

signal defeated(enemy_name: String, world_pos: Vector2)
signal loot_dropped(amount: int, world_pos: Vector2)

const BIT_SCENE_PATH: String = "res://Items/Bit.tscn"
const BIT_SCRIPT_PATH: String = "res://Items/Bit.gd"
const HEALTH_SCENE_PATH: String = "res://Items/HealthPickup.tscn"
const HEALTH_SCRIPT_PATH: String = "res://Items/HealthPickup.gd"
const DRONE_SVG_PATH: String = "res://Assets/NullDrone.svg"

# ==============================================================================
# 1. TUNABLE SETTINGS (Edit here OR in Godot's Inspector panel)
# ==============================================================================
@export_group("Hover Patrol")
@export var patrol_speed: float = 85.0
@export var patrol_distance: float = 135.0
@export var bob_amplitude: float = 10.0
@export var bob_speed: float = 3.2

@export_group("Combat & Telegraph")
@export var enemy_name: String = "Null Drone"
@export var max_hp: int = 8
@export var orb_damage: int = 1
@export var detect_range: float = 490.0
@export var fire_cooldown: float = 2.35
@export var telegraph_duration: float = 0.65
@export var orb_speed: float = 330.0
@export var bits_dropped: int = 3
@export var drop_health_on_death: bool = true
@export var health_drop_shards: int = 2 # 2 = 2/8 (1/4) HP bar (4 drones = +1 HP)
@export var health_drop_full_hp: int = 0 # If > 0, dropped pickup heals this many full HP bars


# ==============================================================================
# 2. LIVE STATE & NODE REFERENCES
# ==============================================================================
var hp: int = max_hp
var is_dead: bool = false

var _origin: Vector2 = Vector2.ZERO
var _patrol_dir: int = -1
var _bob_time: float = 0.0
var _hurt_timer: float = 0.0
var _attack_cd: float = 1.1
var _is_charging: bool = false
var _charge_timer: float = 0.0
var _locked_aim_dir: Vector2 = Vector2.LEFT

var _patch: CharacterBody2D = null
var _patch_ignored: bool = false
var _sprite: AnimatedSprite2D = null
var _laser_line: Line2D = null
var _hurtbox: Area2D = null
var _damage_zone: Area2D = null


# ==============================================================================
# 3. BUILT-IN GODOT LOOP
# ==============================================================================
func _ready() -> void:
	add_to_group("enemy")
	collision_layer = 4 # Layer 3: Enemies pass through Patch and each other
	collision_mask = 1  # Collide with World / Terrain

	hp = max_hp
	_origin = global_position
	_bob_time = randf() * TAU
	_attack_cd = randf_range(0.8, 1.5)

	_ensure_scene_nodes()
	_hurtbox.add_to_group("enemy_hurtbox")
	if not _hurtbox.area_entered.is_connected(_on_hurtbox_area_entered):
		_hurtbox.area_entered.connect(_on_hurtbox_area_entered)

	# Disable passive body contact damage (only fired Error Orbs damage Patch)
	if _damage_zone != null:
		_damage_zone.monitoring = false
		_damage_zone.monitorable = false

	if _sprite != null and _sprite.sprite_frames != null:
		_sprite.play(&"Hover")

	_ensure_patch_ref()


func _physics_process(delta: float) -> void:
	if is_dead:
		return

	_bob_time += delta * bob_speed
	_hurt_timer = max(_hurt_timer - delta, 0.0)
	_attack_cd = max(_attack_cd - delta, 0.0)
	_ensure_patch_ref()

	if _hurt_timer > 0.0:
		velocity = velocity.move_toward(Vector2.ZERO, 880.0 * delta)
	elif _is_charging:
		velocity = velocity.move_toward(Vector2.ZERO, 650.0 * delta)
		_process_charge(delta)
	else:
		_process_hover_patrol(delta)
		_check_start_attack()

	move_and_slide()
	_animate_drone()


# ==============================================================================
# 4. HOVER PATROL & TELEGRAPHED RANGED ATTACK
# ==============================================================================
func _process_hover_patrol(delta: float) -> void:
	var offset_x: float = global_position.x - _origin.x
	if is_on_wall() or (abs(offset_x) >= patrol_distance and sign(offset_x) == _patrol_dir):
		_patrol_dir *= -1

	var target_y: float = _origin.y + sin(_bob_time) * bob_amplitude
	velocity.x = move_toward(velocity.x, float(_patrol_dir) * patrol_speed, 420.0 * delta)
	velocity.y = clamp((target_y - global_position.y) * 6.0, -90.0, 90.0)


func _check_start_attack() -> void:
	if _attack_cd > 0.0 or _patch == null or not is_instance_valid(_patch):
		return
	if _patch.is_dead or _patch.is_dropping_in or _patch.controls_locked:
		return

	var to_patch: Vector2 = (_patch.global_position + Vector2(0.0, -8.0)) - global_position
	if to_patch.length() > detect_range:
		return

	_is_charging = true
	_charge_timer = telegraph_duration
	AudioManager.play_sfx("drone_charge", -2.5)
	_locked_aim_dir = to_patch.normalized()
	_laser_line.visible = true
	_update_laser_line()


func _process_charge(delta: float) -> void:
	_charge_timer -= delta

	# Track Patch during the first 75% of telegraph, then lock angle so the player can dodge cleanly
	if _charge_timer > telegraph_duration * 0.25 and _patch != null and is_instance_valid(_patch):
		var to_patch: Vector2 = (_patch.global_position + Vector2(0.0, -8.0)) - global_position
		if to_patch.length_squared() > 1.0:
			_locked_aim_dir = to_patch.normalized()

	_update_laser_line()

	if _charge_timer <= 0.0:
		_is_charging = false
		_laser_line.visible = false
		_attack_cd = fire_cooldown
		_fire_error_orb(_locked_aim_dir)


func _update_laser_line() -> void:
	var progress: float = 1.0 - clamp(_charge_timer / max(telegraph_duration, 0.01), 0.0, 1.0)
	_laser_line.points = PackedVector2Array([Vector2.ZERO, _locked_aim_dir * 380.0])
	_laser_line.width = lerpf(1.5, 4.0, progress)
	_laser_line.default_color = Color("#FF3D6E", lerpf(0.35, 0.95, progress)) if progress < 0.78 else Color("#FFE14D", 0.95)


func _fire_error_orb(dir_vec: Vector2) -> void:
	var parent_node := get_parent()
	if parent_node == null:
		return
	AudioManager.play_sfx("drone_fire", -2.0)

	var origin: Vector2 = global_position + dir_vec * 22.0

	var orb := Area2D.new()
	orb.add_to_group("enemy_projectile")
	orb.global_position = origin

	var col := CollisionShape2D.new()
	var circle := CircleShape2D.new()
	circle.radius = 10.0
	col.shape = circle
	orb.add_child(col)

	var spin_root := Node2D.new()
	orb.add_child(spin_root)

	var outer := Polygon2D.new()
	outer.polygon = PackedVector2Array([
		Vector2(0, -11), Vector2(11, 0), Vector2(0, 11), Vector2(-11, 0)
	])
	outer.color = Color("#FF3D6E")
	spin_root.add_child(outer)

	var core := Polygon2D.new()
	core.polygon = PackedVector2Array([
		Vector2(0, -5), Vector2(5, 0), Vector2(0, 5), Vector2(-5, 0)
	])
	core.color = Color("#FFE14D")
	spin_root.add_child(core)

	parent_node.add_child(orb)
	velocity -= dir_vec * 90.0 # Crisp recoil kickback

	var done := {"hit": false}
	orb.body_entered.connect(func(body: Node2D) -> void:
		if done["hit"] or body == self:
			return
		if body.is_in_group("player") and body.has_method("take_damage"):
			done["hit"] = true
			var kb: int = -1 if dir_vec.x < 0.0 else 1
			body.take_damage(orb_damage, kb)
			orb.queue_free()
		elif body is TileMapLayer or body is StaticBody2D:
			done["hit"] = true
			orb.queue_free()
	)

	var lifetime: float = 2.1
	var tw := orb.create_tween().set_parallel(true)
	tw.set_process_mode(Tween.TWEEN_PROCESS_PHYSICS)
	tw.tween_property(orb, "global_position", origin + dir_vec * orb_speed * lifetime, lifetime)
	tw.tween_property(spin_root, "rotation", TAU * 3.0, lifetime)
	tw.chain().tween_callback(func() -> void:
		if is_instance_valid(orb) and not done["hit"]:
			orb.queue_free()
	)


# ==============================================================================
# 5. DAMAGE & DEATH
# ==============================================================================
func _on_hurtbox_area_entered(area: Area2D) -> void:
	if is_dead or not area.is_in_group("player_attack") or _hurt_timer > 0.0:
		return

	var dmg: int = int(area.get_meta("damage", 1))
	var is_crit: bool = bool(area.get_meta("is_crit", false))
	var kb_dir: int = int(area.get_meta("knockback_dir", 1))

	hp -= dmg
	_hurt_timer = 0.24
	_is_charging = false
	_laser_line.visible = false
	velocity = Vector2(float(kb_dir) * 230.0, -90.0)

	_spawn_damage_number(dmg, is_crit)

	if _sprite != null:
		_sprite.play(&"Hit")
		_sprite.modulate = Color(2.0, 2.0, 2.0, 1.0)
		var flash := create_tween()
		flash.tween_property(_sprite, "modulate", Color.WHITE, 0.16)

	if hp <= 0:
		_die()
	else:
		AudioManager.play_sfx("enemy_hit", -2.0)


func _die() -> void:
	if is_dead:
		return
	is_dead = true
	AudioManager.play_sfx("enemy_die", -1.0)
	if _laser_line != null:
		_laser_line.visible = false
	if _hurtbox != null:
		_hurtbox.set_deferred("monitoring", false)
		_hurtbox.set_deferred("monitorable", false)
	if _damage_zone != null:
		_damage_zone.set_deferred("monitoring", false)

	var death_pos: Vector2 = global_position
	_spawn_death_burst()
	var dropped: int = _drop_bits()
	_drop_health()
	loot_dropped.emit(dropped, death_pos)
	defeated.emit(enemy_name, death_pos)
	queue_free()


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
	_patch_ignored = true


# ==============================================================================
# 6. FX, DROPS & SCENE FALLBACK BUILDER
# ==============================================================================
func _spawn_damage_number(dmg: int, is_crit: bool) -> void:
	var parent_node := get_parent()
	if parent_node == null:
		return
	var lbl := Label.new()
	lbl.text = "-%d!" % dmg if is_crit else "-%d" % dmg
	lbl.global_position = global_position + Vector2(randf_range(-14.0, 14.0), -42.0)
	lbl.modulate = Color("#FFC93C") if is_crit else Color("#7CF5FF")
	lbl.add_theme_font_size_override("font_size", 18 if is_crit else 14)
	parent_node.add_child(lbl)

	var tw := lbl.create_tween().set_parallel(true)
	tw.tween_property(lbl, "global_position:y", lbl.global_position.y - 30.0, 0.5)
	tw.tween_property(lbl, "modulate:a", 0.0, 0.5).set_delay(0.15)
	tw.chain().tween_callback(lbl.queue_free)


func _spawn_death_burst() -> void:
	var parent_node := get_parent()
	if parent_node == null:
		return
	for i in 12:
		var ang: float = TAU * float(i) / 12.0 + randf_range(-0.2, 0.2)
		var shard := Polygon2D.new()
		var half: float = randf_range(3.5, 6.0)
		shard.polygon = PackedVector2Array([
			Vector2(-half, -half), Vector2(half, -half),
			Vector2(half, half), Vector2(-half, half)
		])
		shard.color = Color("#FF3D6E") if i % 2 == 0 else Color("#FFC93C")
		shard.global_position = global_position
		parent_node.add_child(shard)

		var drift := Vector2(cos(ang), sin(ang)) * randf_range(40.0, 82.0)
		var tw := shard.create_tween().set_parallel(true)
		tw.tween_property(shard, "global_position", global_position + drift, 0.36)
		tw.tween_property(shard, "scale", Vector2.ZERO, 0.36)
		tw.chain().tween_callback(shard.queue_free)


func _drop_bits() -> int:
	var parent_node := get_parent()
	if parent_node == null or bits_dropped <= 0:
		return 0

	var bit_scene: PackedScene = load(BIT_SCENE_PATH) as PackedScene if ResourceLoader.exists(BIT_SCENE_PATH) else null
	var bit_script: Script = load(BIT_SCRIPT_PATH) as Script if (bit_scene == null and ResourceLoader.exists(BIT_SCRIPT_PATH)) else null
	if bit_scene == null and bit_script == null:
		push_warning("NullDrone: Neither %s nor %s could be found." % [BIT_SCENE_PATH, BIT_SCRIPT_PATH])
		return 0

	var origin: Vector2 = global_position
	var spawned_count: int = 0

	for i in bits_dropped:
		var spread: float = (float(i) - float(bits_dropped - 1) * 0.5) * 30.0 + randf_range(-8.0, 8.0)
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
	var parent_node := get_parent()
	if parent_node == null or not drop_health_on_death or (health_drop_shards <= 0 and health_drop_full_hp <= 0):
		return false

	var health_scene: PackedScene = load(HEALTH_SCENE_PATH) as PackedScene if ResourceLoader.exists(HEALTH_SCENE_PATH) else null
	var health_script: Script = load(HEALTH_SCRIPT_PATH) as Script if (health_scene == null and ResourceLoader.exists(HEALTH_SCRIPT_PATH)) else null
	if health_scene == null and health_script == null:
		push_warning("NullDrone: Neither %s nor %s could be found. Add res://Items/HealthPickup.gd to enable health drops." % [HEALTH_SCENE_PATH, HEALTH_SCRIPT_PATH])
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

	var origin: Vector2 = global_position
	if parent_node is Node2D:
		pickup.position = (parent_node as Node2D).to_local(origin)
	else:
		pickup.position = origin

	parent_node.call_deferred("add_child", pickup)
	if pickup.has_method("launch_drop"):
		pickup.call_deferred("launch_drop", 52.0)
	return true


func _ensure_scene_nodes() -> void:
	_laser_line = get_node_or_null("AimLaser") as Line2D
	if _laser_line == null:
		_laser_line = Line2D.new()
		_laser_line.name = "AimLaser"
		_laser_line.visible = false
		_laser_line.z_index = -1
		add_child(_laser_line)

	if get_node_or_null("CollisionShape2D") == null:
		var body_col := CollisionShape2D.new()
		var body_circle := CircleShape2D.new()
		body_circle.radius = 20.0
		body_col.shape = body_circle
		add_child(body_col)

	_hurtbox = get_node_or_null("Hurtbox") as Area2D
	if _hurtbox == null:
		_hurtbox = Area2D.new()
		_hurtbox.name = "Hurtbox"
		var hurt_col := CollisionShape2D.new()
		var hurt_circle := CircleShape2D.new()
		hurt_circle.radius = 30.0
		hurt_col.shape = hurt_circle
		_hurtbox.add_child(hurt_col)
		add_child(_hurtbox)

	_damage_zone = get_node_or_null("DamageZone") as Area2D

	_sprite = get_node_or_null("AnimatedSprite2D") as AnimatedSprite2D
	if _sprite == null:
		_sprite = AnimatedSprite2D.new()
		_sprite.name = "AnimatedSprite2D"
		_sprite.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
		_sprite.scale = Vector2(0.25, 0.25)
		add_child(_sprite)

	if _sprite.sprite_frames == null and ResourceLoader.exists(DRONE_SVG_PATH):
		var sheet := load(DRONE_SVG_PATH) as Texture2D
		var frames := SpriteFrames.new()
		frames.remove_animation(&"default")
		_add_sheet_anim(frames, &"Hover", sheet, 0, 8, 12.0, true)
		_add_sheet_anim(frames, &"Charge", sheet, 512, 4, 8.0, false)
		_add_sheet_anim(frames, &"Hit", sheet, 1024, 4, 14.0, false)
		_sprite.sprite_frames = frames


func _add_sheet_anim(frames: SpriteFrames, anim_name: StringName, sheet: Texture2D, row_y: int, count: int, fps: float, loop: bool) -> void:
	frames.add_animation(anim_name)
	frames.set_animation_speed(anim_name, fps)
	frames.set_animation_loop(anim_name, loop)
	for i in count:
		var atlas := AtlasTexture.new()
		atlas.atlas = sheet
		atlas.region = Rect2(i * 512, row_y, 512, 512)
		frames.add_frame(anim_name, atlas)


func _animate_drone() -> void:
	if _sprite == null or _sprite.sprite_frames == null:
		return

	if _is_charging:
		_sprite.flip_h = _locked_aim_dir.x < 0.0
	elif _patch != null and is_instance_valid(_patch) and global_position.distance_to(_patch.global_position) < detect_range:
		_sprite.flip_h = _patch.global_position.x < global_position.x
	else:
		_sprite.flip_h = _patrol_dir < 0

	if _hurt_timer > 0.0:
		if _sprite.animation != &"Hit":
			_sprite.play(&"Hit")
	elif _is_charging:
		if _sprite.animation != &"Charge":
			_sprite.play(&"Charge")
	else:
		if _sprite.animation != &"Hover":
			_sprite.play(&"Hover")
