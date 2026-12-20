extends Area2D

# ==============================================================================
# HEALTH PICKUP (Fractional HP shard dropped by Glitch Bug & Null Drone)
# Save as: res://Items/HealthPickup.gd (no .tscn needed)
# ==============================================================================
@export var shard_value: int = 1      # 1 = 1/8 bar, 2 = 2/8 (1/4) bar
@export var shards_per_hp: int = 8    # 8 shards = +1 full HP
@export var full_hp_value: int = 0    # If > 0, heals this many full HP bars directly
@export var lifetime: float = 14.0
@export var magnet_range: float = 72.0
@export var magnet_speed: float = 280.0
@export var bob_amplitude: float = 4.0
@export var bob_speed: float = 4.5

var velocity: Vector2 = Vector2.ZERO
var _gravity: float = ProjectSettings.get_setting("physics/2d/default_gravity")
var _grounded: bool = false
var _ground_y: float = 0.0
var _bounces_left: int = 1
var _pickup_delay: float = 0.0
var _bob_time: float = 0.0
var _life_timer: float = 0.0
var _collected: bool = false
var _patch: Node2D = null
var _visual_root: Node2D = null


func _ready() -> void:
	collision_layer = 0
	collision_mask = 1 # World / Terrain and Patch on layer 1
	monitoring = true
	monitorable = false
	z_index = 5
	add_to_group("health_pickup")

	_life_timer = lifetime
	_bob_time = randf() * TAU
	_ground_y = global_position.y

	_ensure_nodes()
	if not body_entered.is_connected(_on_body_entered):
		body_entered.connect(_on_body_entered)


func launch_drop(horizontal_speed: float = 0.0) -> void:
	velocity = Vector2(horizontal_speed, -210.0)
	_grounded = false
	_bounces_left = 1
	_pickup_delay = 0.18


func _physics_process(delta: float) -> void:
	if _collected:
		return

	_pickup_delay = maxf(_pickup_delay - delta, 0.0)
	_bob_time += delta * bob_speed
	_life_timer -= delta

	# Fade out over the final 2 seconds before despawning
	if _life_timer <= 0.0:
		queue_free()
		return
	elif _life_timer < 2.0:
		modulate.a = clampf(_life_timer / 2.0, 0.0, 1.0)

	_ensure_patch_ref()

	# Gentle magnet pull toward an injured Patch within range
	var pulling: bool = false
	if _pickup_delay <= 0.0 and _can_heal_body(_patch):
		var to_patch: Vector2 = (_patch.global_position + Vector2(0.0, -4.0)) - global_position
		if to_patch.length() <= magnet_range and to_patch.length_squared() > 1.0:
			pulling = true
			_grounded = false
			global_position += to_patch.normalized() * magnet_speed * delta
			velocity = Vector2.ZERO

	if not pulling:
		if _grounded:
			global_position.y = _ground_y - 2.0 + sin(_bob_time) * bob_amplitude
		else:
			_step_falling(delta)

	if _visual_root != null:
		var base_scale: float = 1.32 if full_hp_value > 0 else (1.15 if shard_value >= 2 else 0.95)
		var pulse: float = base_scale * (1.0 + sin(_bob_time * 1.4) * 0.08)
		_visual_root.scale = Vector2(pulse, pulse)

	# Overlap check handles Patch taking damage while already standing on the orb
	if _pickup_delay <= 0.0 and _patch != null and is_instance_valid(_patch):
		if overlaps_body(_patch) and _can_heal_body(_patch):
			_collect(_patch)


func _step_falling(delta: float) -> void:
	var space := get_world_2d().direct_space_state
	velocity.y = minf(velocity.y + _gravity * delta, 520.0)
	velocity.x = move_toward(velocity.x, 0.0, 220.0 * delta)

	var exclude_rids: Array[RID] = []
	if _patch != null and is_instance_valid(_patch) and _patch is CollisionObject2D:
		exclude_rids.append((_patch as CollisionObject2D).get_rid())

	# Horizontal wall bounce
	if absf(velocity.x) > 1.0:
		var dir_x: float = signf(velocity.x)
		var wall_to: Vector2 = global_position + Vector2(dir_x * (absf(velocity.x) * delta + 10.0), 0.0)
		var wall_q := PhysicsRayQueryParameters2D.create(global_position, wall_to, 1, exclude_rids)
		wall_q.collide_with_areas = false
		wall_q.collide_with_bodies = true
		if not space.intersect_ray(wall_q).is_empty():
			velocity.x = -velocity.x * 0.4

	var next_pos: Vector2 = global_position + velocity * delta

	# Downward floor check (runs while falling so upward hops clear one-way platforms)
	if velocity.y >= 0.0:
		var floor_to := Vector2(next_pos.x, next_pos.y + 12.0)
		var floor_q := PhysicsRayQueryParameters2D.create(global_position, floor_to, 1, exclude_rids)
		floor_q.collide_with_areas = false
		floor_q.collide_with_bodies = true
		var floor_hit: Dictionary = space.intersect_ray(floor_q)
		if not floor_hit.is_empty():
			var hit_pos: Vector2 = floor_hit["position"]
			global_position = Vector2(next_pos.x, hit_pos.y - 12.0)
			if velocity.y > 140.0 and _bounces_left > 0:
				velocity.y = -velocity.y * 0.35
				velocity.x *= 0.55
				_bounces_left -= 1
			else:
				_grounded = true
				_ground_y = global_position.y
				velocity = Vector2.ZERO
			return

	global_position = next_pos


func _on_body_entered(body: Node2D) -> void:
	if _collected or _pickup_delay > 0.0:
		return
	if _can_heal_body(body):
		_collect(body)


func _can_heal_body(body: Node2D) -> bool:
	if body == null or not is_instance_valid(body):
		return false
	if not body.is_in_group("player") or not body.has_method("heal"):
		return false
	if body.get("is_dead") == true:
		return false
	var cur_hp: Variant = body.get("hp")
	var max_hp_val: Variant = body.get("max_hp")
	if (cur_hp is int or cur_hp is float) and (max_hp_val is int or max_hp_val is float):
		if cur_hp >= max_hp_val:
			return false
	return true


func _collect(body: Node2D) -> void:
	_collected = true
	set_deferred("monitoring", false)

	var needed: int = maxi(shards_per_hp, 1)
	var gained_shards: int = maxi(shard_value, 1)
	var gs := get_node_or_null("/root/GameState")
	var current_shards: int = int(gs.health_shards) if (gs != null and "health_shards" in gs) else int(body.get_meta("health_shards", 0))
	var full_hp_gained: int = 0
	var remaining_shards: int = current_shards
	if full_hp_value > 0:
		full_hp_gained = full_hp_value
		var gs_per_hp: int = int(gs.health_shards_per_hp) if (gs != null and "health_shards_per_hp" in gs) else needed
		remaining_shards = maxi(current_shards, 0) % maxi(gs_per_hp, 1)
	else:
		var total_shards: int = current_shards + gained_shards
		while total_shards >= needed:
			total_shards -= needed
			full_hp_gained += 1
		remaining_shards = total_shards

	if full_hp_gained > 0:
		body.heal(full_hp_gained)
		var cur_hp: Variant = body.get("hp")
		var max_hp_val: Variant = body.get("max_hp")
		if (cur_hp is int or cur_hp is float) and (max_hp_val is int or max_hp_val is float) and cur_hp >= max_hp_val:
			remaining_shards = 0

	if gs != null and gs.has_method("set_health_shards"):
		gs.set_health_shards(remaining_shards, needed, body)
	else:
		body.set_meta("health_shards", remaining_shards)
		body.set_meta("health_shards_per_hp", needed)

	if full_hp_gained > 0:
		_spawn_heal_popup(body.global_position, "+%d HP!" % full_hp_gained, Color("#FFE14D"), 16)
	else:
		_spawn_heal_popup(
			body.global_position,
			"+%s HP (%d/%d)" % [_format_fraction(gained_shards, needed), remaining_shards, needed],
			Color("#4ADE80"),
			14
		)

	queue_free()


func _format_fraction(num: int, den: int) -> String:
	var g: int = _gcd(num, den)
	return "%d/%d" % [roundi(float(num) / float(g)), roundi(float(den) / float(g))]


func _gcd(a: int, b: int) -> int:
	var x: int = absi(a)
	var y: int = absi(b)
	while y != 0:
		var t: int = x % y
		x = y
		y = t
	return maxi(x, 1)


func _spawn_heal_popup(world_pos: Vector2, text: String, color: Color, font_size: int) -> void:
	var parent_node := get_parent()
	if parent_node == null:
		return
	var lbl := Label.new()
	lbl.text = text
	lbl.global_position = world_pos + Vector2(-34.0, -50.0)
	lbl.modulate = color
	lbl.add_theme_font_size_override("font_size", font_size)
	parent_node.add_child(lbl)

	var tw := lbl.create_tween().set_parallel(true)
	tw.tween_property(lbl, "global_position:y", lbl.global_position.y - 30.0, 0.55)
	tw.tween_property(lbl, "modulate:a", 0.0, 0.55).set_delay(0.18)
	tw.chain().tween_callback(lbl.queue_free)


func _ensure_patch_ref() -> void:
	if _patch != null and is_instance_valid(_patch):
		return
	var players := get_tree().get_nodes_in_group("player")
	if not players.is_empty() and players[0] is Node2D:
		_patch = players[0] as Node2D


func _ensure_nodes() -> void:
	if get_node_or_null("CollisionShape2D") == null:
		var col := CollisionShape2D.new()
		var circle := CircleShape2D.new()
		circle.radius = 18.0
		col.shape = circle
		add_child(col)

	_visual_root = get_node_or_null("Visual") as Node2D
	if _visual_root == null:
		_visual_root = Node2D.new()
		_visual_root.name = "Visual"
		add_child(_visual_root)

		var halo := Polygon2D.new()
		halo.polygon = _build_circle(13.5, 12)
		halo.color = Color("#FFE14D", 0.42) if full_hp_value > 0 else Color("#4ADE80", 0.28)
		_visual_root.add_child(halo)

		var badge := Polygon2D.new()
		badge.polygon = _build_circle(9.5, 12)
		badge.color = Color("#141824", 0.92)
		_visual_root.add_child(badge)

		var v_bar := Polygon2D.new()
		v_bar.polygon = PackedVector2Array([
			Vector2(-2.5, -6.5), Vector2(2.5, -6.5),
			Vector2(2.5, 6.5), Vector2(-2.5, 6.5),
		])
		v_bar.color = Color("#4ADE80")
		_visual_root.add_child(v_bar)

		var h_bar := Polygon2D.new()
		h_bar.polygon = PackedVector2Array([
			Vector2(-6.5, -2.5), Vector2(6.5, -2.5),
			Vector2(6.5, 2.5), Vector2(-6.5, 2.5),
		])
		h_bar.color = Color("#4ADE80")
		_visual_root.add_child(h_bar)

		var core := Polygon2D.new()
		core.polygon = PackedVector2Array([
			Vector2(-1.2, -4.0), Vector2(1.2, -4.0),
			Vector2(1.2, 4.0), Vector2(-1.2, 4.0),
		])
		core.color = Color("#FFFFFF", 0.9)
		_visual_root.add_child(core)

		var core_h := Polygon2D.new()
		core_h.polygon = PackedVector2Array([
			Vector2(-4.0, -1.2), Vector2(4.0, -1.2),
			Vector2(4.0, 1.2), Vector2(-4.0, 1.2),
		])
		core_h.color = Color("#FFFFFF", 0.9)
		_visual_root.add_child(core_h)


func _build_circle(radius: float, segments: int) -> PackedVector2Array:
	var pts := PackedVector2Array()
	for i in segments:
		var ang: float = TAU * float(i) / float(segments)
		pts.append(Vector2(cos(ang), sin(ang)) * radius)
	return pts
