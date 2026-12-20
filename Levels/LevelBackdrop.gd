extends CanvasLayer

@export_enum("Boot Meadow", "Memory Bus", "Overclock Core", "Kernel Citadel") var biome: int = 0
@export var sector_title: String = "SECTOR 01 // BOOT MEADOW"

const PALETTES: Array[Dictionary] = [
	{"bg": Color("#0E1420"), "chip": Color("#151E2E"), "trace": Color("#2EC4B6", 0.22), "accent": Color("#7CF5FF")},
	{"bg": Color("#0B1122"), "chip": Color("#131D38"), "trace": Color("#3A86FF", 0.25), "accent": Color("#7CF5FF")},
	{"bg": Color("#17121C"), "chip": Color("#241B2D"), "trace": Color("#FF9F1C", 0.22), "accent": Color("#FFC93C")},
	{"bg": Color("#140B1A"), "chip": Color("#22122E"), "trace": Color("#FF3D6E", 0.24), "accent": Color("#FF3D6E")},
]

var _drift_nodes: Array[Dictionary] = []

func _ready() -> void:
	layer = -10
	var p: Dictionary = PALETTES[clampi(biome, 0, PALETTES.size() - 1)]
	var vp: Vector2 = get_viewport().get_visible_rect().size
	if vp == Vector2.ZERO:
		vp = Vector2(1152, 648)

	var bg := ColorRect.new()
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bg.color = p["bg"]
	add_child(bg)

	# Motherboard silhouette blocks
	var chips: Array[Rect2] = [
		Rect2(70, 70, 170, 100),
		Rect2(440, 50, 210, 80),
		Rect2(860, 85, 190, 115),
		Rect2(140, 390, 150, 110),
		Rect2(680, 360, 220, 120),
	]
	for r in chips:
		var c := ColorRect.new()
		c.position = r.position
		c.size = r.size
		c.mouse_filter = Control.MOUSE_FILTER_IGNORE
		c.color = p["chip"]
		add_child(c)

	# Background circuit traces
	var traces: Array[PackedVector2Array] = [
		PackedVector2Array([Vector2(-20, 130), Vector2(310, 130), Vector2(370, 190), Vector2(720, 190)]),
		PackedVector2Array([Vector2(1180, 160), Vector2(880, 160), Vector2(820, 230), Vector2(540, 230)]),
		PackedVector2Array([Vector2(-20, 440), Vector2(260, 440), Vector2(320, 380), Vector2(610, 380)]),
		PackedVector2Array([Vector2(1180, 480), Vector2(920, 480), Vector2(860, 420), Vector2(640, 420)]),
	]
	for pts in traces:
		var line := Line2D.new()
		line.points = pts
		line.width = 2.5
		line.default_color = p["trace"]
		add_child(line)

	# Ambient floating binary tokens
	var tokens: Array[String] = ["0", "1", "01", "10", "0xF"]
	for i in 12:
		var lbl := Label.new()
		lbl.text = tokens[i % tokens.size()]
		lbl.position = Vector2(randf_range(0.0, vp.x), randf_range(40.0, vp.y - 60.0))
		lbl.modulate = Color(p["accent"], 0.20)
		lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(lbl)
		_drift_nodes.append({
			"node": lbl,
			"speed": randf_range(16.0, 42.0) * (-1.0 if i % 2 == 0 else 1.0),
		})

	_show_sector_banner(p["accent"])

func _process(delta: float) -> void:
	var width: float = max(get_viewport().get_visible_rect().size.x, 1152.0)
	for item in _drift_nodes:
		var lbl: Label = item["node"]
		lbl.position.x += float(item["speed"]) * delta
		if lbl.position.x > width + 30.0:
			lbl.position.x = -30.0
		elif lbl.position.x < -30.0:
			lbl.position.x = width + 30.0

func _show_sector_banner(accent: Color) -> void:
	if sector_title.is_empty():
		return
	var banner_layer := CanvasLayer.new()
	banner_layer.layer = 15
	add_child(banner_layer)

	var lbl := Label.new()
	lbl.text = sector_title
	lbl.set_anchors_preset(Control.PRESET_TOP_WIDE)
	lbl.offset_top = 24.0
	lbl.offset_bottom = 64.0
	lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lbl.modulate = Color(accent, 0.0)
	lbl.add_theme_font_size_override("font_size", 22)
	lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	banner_layer.add_child(lbl)

	var tween := create_tween()
	tween.tween_property(lbl, "modulate:a", 0.95, 0.45)
	tween.tween_interval(2.0)
	tween.tween_property(lbl, "modulate:a", 0.0, 0.65)
	tween.tween_callback(banner_layer.queue_free)
