extends Area2D

@export var value: int = 1
@export var bob_amplitude: float = 5.0
@export var bob_speed: float = 3.8
@export var magnet_radius: float = 88.0
@export var magnet_speed: float = 360.0

static var _shared_frames: SpriteFrames = null

var _sprite: AnimatedSprite2D
var _bob_time: float = 0.0
var _pickup_delay: float = 0.0
var _is_dropping: bool = false
var _collected: bool = false


func _ready() -> void:
	_bob_time = randf() * TAU
	_setup_visuals()
	_setup_collision()
	body_entered.connect(_on_body_entered)


func _physics_process(delta: float) -> void:
	if _collected:
		return

	if _pickup_delay > 0.0:
		_pickup_delay = max(_pickup_delay - delta, 0.0)

	if not _is_dropping and _sprite != null:
		_bob_time += delta * bob_speed
		_sprite.position.y = sin(_bob_time) * bob_amplitude

	# Soft magnet pull toward Patch once ready to be picked up
	if _pickup_delay <= 0.0 and not _is_dropping:
		var player := get_tree().get_first_node_in_group("player") as Node2D
		if player != null and is_instance_valid(player) and not bool(player.get("is_dead")):
			var to_player: Vector2 = player.global_position - global_position
			var dist: float = to_player.length()
			if dist > 1.0 and dist <= magnet_radius:
				var pull: float = lerp(magnet_speed, magnet_speed * 0.45, dist / magnet_radius)
				global_position += to_player.normalized() * pull * delta


func launch_drop(spread_x: float = 0.0) -> void:
	_is_dropping = true
	_pickup_delay = 0.22

	var start_pos: Vector2 = global_position
	var peak_y: float = start_pos.y - randf_range(30.0, 44.0)
	var end_x: float = start_pos.x + spread_x
	var end_y: float = start_pos.y - 6.0

	var x_tween := create_tween()
	x_tween.tween_property(self, "global_position:x", end_x, 0.34).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)

	var y_tween := create_tween()
	y_tween.tween_property(self, "global_position:y", peak_y, 0.16).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	y_tween.tween_property(self, "global_position:y", end_y, 0.18).set_trans(Tween.TRANS_BOUNCE).set_ease(Tween.EASE_OUT)
	y_tween.tween_callback(func() -> void:
		_is_dropping = false
		_check_overlapping_player()
	)


func _setup_visuals() -> void:
	_sprite = get_node_or_null("AnimatedSprite2D") as AnimatedSprite2D
	if _sprite == null:
		_sprite = AnimatedSprite2D.new()
		_sprite.name = "AnimatedSprite2D"
		add_child(_sprite)

	_sprite.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	_sprite.scale = Vector2(0.36, 0.36)

	var frames := _get_shared_frames()
	if frames != null:
		_sprite.sprite_frames = frames
		_sprite.play(&"Spin")
		_sprite.frame = randi() % 12
	else:
		var fallback := Polygon2D.new()
		fallback.color = Color("#FFC93C")
		var pts := PackedVector2Array()
		for i in 8:
			var ang: float = TAU * float(i) / 8.0
			pts.append(Vector2(cos(ang), sin(ang)) * 12.0)
		fallback.polygon = pts
		add_child(fallback)


func _setup_collision() -> void:
	if get_node_or_null("CollisionShape2D") != null:
		return
	var col := CollisionShape2D.new()
	col.name = "CollisionShape2D"
	var circle := CircleShape2D.new()
	circle.radius = 18.0
	col.shape = circle
	add_child(col)


static func _get_shared_frames() -> SpriteFrames:
	if _shared_frames != null:
		return _shared_frames
	if not ResourceLoader.exists("res://Assets/Bit_Frames.svg"):
		return null

	var tex: Texture2D = load("res://Assets/Bit_Frames.svg")
	var frames := SpriteFrames.new()
	frames.add_animation(&"Spin")
	frames.set_animation_loop(&"Spin", true)
	frames.set_animation_speed(&"Spin", 14.0)

	for col in 12:
		var atlas := AtlasTexture.new()
		atlas.atlas = tex
		atlas.region = Rect2(col * 128, 0, 128, 128)
		frames.add_frame(&"Spin", atlas)

	_shared_frames = frames
	return _shared_frames


func _on_body_entered(body: Node2D) -> void:
	if _collected or _pickup_delay > 0.0:
		return
	if body.has_method("add_coins") and not bool(body.get("is_dead")):
		_collect(body)


func _check_overlapping_player() -> void:
	if _collected:
		return
	for body in get_overlapping_bodies():
		if body.has_method("add_coins") and not bool(body.get("is_dead")):
			_collect(body)
			return


func _collect(collector: Node2D) -> void:
	_collected = true
	set_deferred("monitoring", false)
	collector.add_coins(value)
	AudioManager.play_bit_pickup(value >= 5)
	_spawn_pickup_fx()
	queue_free()


func _spawn_pickup_fx() -> void:
	var host: Node = get_parent()
	if host == null:
		return

	var lbl := Label.new()
	lbl.text = "+%d" % value
	lbl.global_position = global_position + Vector2(-10.0, -24.0)
	lbl.modulate = Color("#FFC93C")
	lbl.add_theme_font_size_override("font_size", 15)
	host.add_child(lbl)

	var lbl_tw := lbl.create_tween().set_parallel(true)
	lbl_tw.tween_property(lbl, "global_position:y", lbl.global_position.y - 26.0, 0.38)
	lbl_tw.tween_property(lbl, "modulate:a", 0.0, 0.38)
	lbl_tw.chain().tween_callback(lbl.queue_free)

	for i in 4:
		var ang: float = TAU * float(i) / 4.0 + randf_range(-0.3, 0.3)
		var spark := Polygon2D.new()
		spark.polygon = PackedVector2Array([
			Vector2(-3, -3), Vector2(3, -3), Vector2(3, 3), Vector2(-3, 3)
		])
		spark.color = Color("#FFC93C") if i % 2 == 0 else Color("#7CF5FF")
		spark.global_position = global_position
		host.add_child(spark)

		var drift := Vector2(cos(ang), sin(ang)) * randf_range(22.0, 38.0)
		var sp_tw := spark.create_tween().set_parallel(true)
		sp_tw.tween_property(spark, "global_position", global_position + drift, 0.28)
		sp_tw.tween_property(spark, "scale", Vector2.ZERO, 0.28)
		sp_tw.chain().tween_callback(spark.queue_free)
