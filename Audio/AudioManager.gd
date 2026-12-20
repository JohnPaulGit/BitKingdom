extends Node

signal settings_changed

const SETTINGS_PATH: String = "user://audio_settings.cfg"
const SFX_DIR: String = "res://Audio/SFX/"
const BGM_DIR: String = "res://Audio/BGM/"
const EXTENSIONS: Array[String] = [".wav", ".ogg", ".mp3"]
const SFX_POOL_SIZE: int = 16

const BUS_MASTER: String = "Master"
const BUS_BGM: String = "BGM"
const BUS_SFX: String = "SFX"
const SFX_INTERNAL_SCALE: float = 0.30

# --- Volume & Mute State (0.0 to 1.0 shown in UI) ---
var _volumes: Dictionary = {
	BUS_MASTER: 0.85,
	BUS_BGM: 0.85,
	BUS_SFX: 1.0,
}
var _muted: Dictionary = {
	BUS_MASTER: false,
	BUS_BGM: false,
	BUS_SFX: false,
}

# --- Caches & Players ---
var _sfx_cache: Dictionary = {}
var _bgm_cache: Dictionary = {}
var _sfx_pool: Array[AudioStreamPlayer] = []
var _sfx_pool_idx: int = 0
var _sfx_last_played: Dictionary = {}

var _bgm_players: Array[AudioStreamPlayer] = []
var _active_bgm_idx: int = 0
var _current_bgm_id: String = ""
var _bgm_fade_tween: Tween = null
var _bgm_pitch_tween: Tween = null
var _bgm_volume_tween: Tween = null
var _stinger_player: AudioStreamPlayer = null

# --- Bit Pickup Combo Pitch Tracker ---
var _bit_combo: int = 0
var _bit_last_time: float = -10.0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_setup_buses()
	_build_players()
	load_settings()
	_apply_all_bus_settings()


# ==============================================================================
# 1. AUDIO BUSES & SAVED SETTINGS (Separate from user://save.cfg)
# ==============================================================================
func _setup_buses() -> void:
	for bus_name in [BUS_BGM, BUS_SFX]:
		if AudioServer.get_bus_index(bus_name) == -1:
			AudioServer.add_bus()
			var idx: int = AudioServer.bus_count - 1
			AudioServer.set_bus_name(idx, bus_name)
			AudioServer.set_bus_send(idx, BUS_MASTER)


func _build_players() -> void:
	for i in 2:
		var p := AudioStreamPlayer.new()
		p.bus = BUS_BGM
		p.process_mode = Node.PROCESS_MODE_ALWAYS
		add_child(p)
		_bgm_players.append(p)

	_stinger_player = AudioStreamPlayer.new()
	_stinger_player.bus = BUS_BGM
	_stinger_player.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(_stinger_player)

	for i in SFX_POOL_SIZE:
		var s := AudioStreamPlayer.new()
		s.bus = BUS_SFX
		s.process_mode = Node.PROCESS_MODE_ALWAYS
		add_child(s)
		_sfx_pool.append(s)


func set_bus_volume(bus_name: String, linear_val: float) -> void:
	if not _volumes.has(bus_name):
		return
	_volumes[bus_name] = clampf(linear_val, 0.0, 1.0)
	_apply_bus(bus_name)
	save_settings()
	settings_changed.emit()


func get_bus_volume(bus_name: String) -> float:
	return float(_volumes.get(bus_name, 1.0))


func set_bus_muted(bus_name: String, muted: bool) -> void:
	if not _muted.has(bus_name):
		return
	_muted[bus_name] = muted
	_apply_bus(bus_name)
	save_settings()
	settings_changed.emit()


func is_bus_muted(bus_name: String) -> bool:
	return bool(_muted.get(bus_name, false))


func _apply_all_bus_settings() -> void:
	for bus_name in [BUS_MASTER, BUS_BGM, BUS_SFX]:
		_apply_bus(bus_name)


func _apply_bus(bus_name: String) -> void:
	var idx: int = AudioServer.get_bus_index(bus_name)
	if idx == -1:
		return
	var vol: float = float(_volumes.get(bus_name, 1.0))
	var muted: bool = bool(_muted.get(bus_name, false))
	var effective_vol: float = vol * SFX_INTERNAL_SCALE if bus_name == BUS_SFX else vol
	AudioServer.set_bus_mute(idx, muted or vol <= 0.001)
	AudioServer.set_bus_volume_db(idx, linear_to_db(maxf(effective_vol, 0.0001)))


func save_settings() -> void:
	var cfg := ConfigFile.new()
	for bus_name in [BUS_MASTER, BUS_BGM, BUS_SFX]:
		cfg.set_value("volume", bus_name, _volumes[bus_name])
		cfg.set_value("mute", bus_name, _muted[bus_name])
	cfg.save(SETTINGS_PATH)


func load_settings() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) != OK:
		return
	for bus_name in [BUS_MASTER, BUS_BGM, BUS_SFX]:
		_volumes[bus_name] = clampf(float(cfg.get_value("volume", bus_name, _volumes[bus_name])), 0.0, 1.0)
		_muted[bus_name] = bool(cfg.get_value("mute", bus_name, false))


# ==============================================================================
# 2. SFX PLAYBACK (Pooled, Pitch-Varied, Anti-Spam Guarded)
# ==============================================================================
func play_sfx(
	sfx_id: String,
	volume_db: float = 0.0,
	pitch_scale: float = 1.0,
	pitch_jitter: float = 0.06,
	min_interval: float = 0.03
) -> void:
	var now: float = float(Time.get_ticks_msec()) * 0.001
	var prev: float = float(_sfx_last_played.get(sfx_id, -10.0))
	if now - prev < min_interval:
		return

	var stream: AudioStream = _load_stream(_sfx_cache, SFX_DIR, sfx_id, false)
	if stream == null:
		return

	_sfx_last_played[sfx_id] = now
	var player: AudioStreamPlayer = _pick_sfx_player()
	player.stream = stream
	player.volume_db = volume_db
	var jitter: float = randf_range(-pitch_jitter, pitch_jitter) if pitch_jitter > 0.0 else 0.0
	player.pitch_scale = maxf(pitch_scale + jitter, 0.25)
	player.play()


func play_bit_pickup(is_gold: bool = false) -> void:
	var now: float = float(Time.get_ticks_msec()) * 0.001
	if now - _bit_last_time <= 0.65:
		_bit_combo = mini(_bit_combo + 1, 8)
	else:
		_bit_combo = 0
	_bit_last_time = now

	var base_pitch: float = 1.12 if is_gold else 1.0
	var combo_pitch: float = base_pitch + float(_bit_combo) * 0.055
	play_sfx("bit_pickup", -1.5, combo_pitch, 0.015, 0.02)


func _pick_sfx_player() -> AudioStreamPlayer:
	for p in _sfx_pool:
		if not p.playing:
			return p
	var chosen: AudioStreamPlayer = _sfx_pool[_sfx_pool_idx]
	_sfx_pool_idx = (_sfx_pool_idx + 1) % _sfx_pool.size()
	return chosen


# ==============================================================================
# 3. BGM CROSSFADER & STINGERS
# ==============================================================================
func play_bgm(track_id: String, fade_seconds: float = 0.85, restart_if_same: bool = false, volume_db: float = -2.5) -> void:
	if track_id.is_empty():
		stop_bgm(fade_seconds)
		return
	if track_id == _current_bgm_id and not restart_if_same:
		var current_p: AudioStreamPlayer = _bgm_players[_active_bgm_idx]
		if current_p.playing:
			return

	var stream: AudioStream = _load_stream(_bgm_cache, BGM_DIR, track_id, true)
	if stream == null:
		stop_bgm(fade_seconds)
		return

	if _bgm_fade_tween != null and _bgm_fade_tween.is_valid():
		_bgm_fade_tween.kill()
	if _bgm_volume_tween != null and _bgm_volume_tween.is_valid():
		_bgm_volume_tween.kill()
	if _bgm_pitch_tween != null and _bgm_pitch_tween.is_valid():
		_bgm_pitch_tween.kill()

	var old_player: AudioStreamPlayer = _bgm_players[_active_bgm_idx]
	var next_idx: int = 1 - _active_bgm_idx
	var new_player: AudioStreamPlayer = _bgm_players[next_idx]

	_active_bgm_idx = next_idx
	_current_bgm_id = track_id

	new_player.stream = stream
	new_player.pitch_scale = 1.0
	new_player.volume_db = -42.0 if fade_seconds > 0.0 else volume_db
	new_player.play()

	if fade_seconds <= 0.0:
		old_player.stop()
		return

	_bgm_fade_tween = create_tween().set_parallel(true)
	_bgm_fade_tween.tween_property(new_player, "volume_db", volume_db, fade_seconds)\
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	if old_player.playing:
		_bgm_fade_tween.tween_property(old_player, "volume_db", -45.0, fade_seconds)\
			.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
		_bgm_fade_tween.chain().tween_callback(old_player.stop)


func stop_bgm(fade_seconds: float = 0.6) -> void:
	_current_bgm_id = ""
	if _bgm_fade_tween != null and _bgm_fade_tween.is_valid():
		_bgm_fade_tween.kill()
	if _bgm_volume_tween != null and _bgm_volume_tween.is_valid():
		_bgm_volume_tween.kill()
	if _bgm_pitch_tween != null and _bgm_pitch_tween.is_valid():
		_bgm_pitch_tween.kill()

	var playing_players: Array[AudioStreamPlayer] = []
	for p in _bgm_players:
		if p.playing:
			playing_players.append(p)
	if playing_players.is_empty():
		return

	if fade_seconds <= 0.0:
		for p in playing_players:
			p.stop()
		return

	_bgm_fade_tween = create_tween().set_parallel(true)
	for p in playing_players:
		_bgm_fade_tween.tween_property(p, "volume_db", -45.0, fade_seconds)\
			.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	_bgm_fade_tween.chain().tween_callback(func() -> void:
		for p in playing_players:
			if is_instance_valid(p):
				p.stop()
	)


func set_bgm_pitch(target_pitch: float, duration: float = 0.35) -> void:
	var active_p: AudioStreamPlayer = _bgm_players[_active_bgm_idx]
	if not active_p.playing:
		return
	if _bgm_pitch_tween != null and _bgm_pitch_tween.is_valid():
		_bgm_pitch_tween.kill()
	if duration <= 0.0:
		active_p.pitch_scale = target_pitch
		return
	_bgm_pitch_tween = create_tween()
	_bgm_pitch_tween.tween_property(active_p, "pitch_scale", target_pitch, duration)\
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)


func is_bgm_fading() -> bool:
	return _bgm_fade_tween != null and _bgm_fade_tween.is_valid() and _bgm_fade_tween.is_running()


func set_bgm_volume(target_db: float, duration: float = 0.0) -> void:
	var active_p: AudioStreamPlayer = _bgm_players[_active_bgm_idx]
	if not active_p.playing or is_bgm_fading():
		return
	if _bgm_volume_tween != null and _bgm_volume_tween.is_valid():
		_bgm_volume_tween.kill()
	if duration <= 0.0:
		active_p.volume_db = target_db
		return
	_bgm_volume_tween = create_tween()
	_bgm_volume_tween.tween_property(active_p, "volume_db", target_db, duration)\
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)


func play_stinger(track_id: String, volume_db: float = -2.0, stop_current_bgm: bool = true) -> void:
	var stream: AudioStream = _load_stream(_bgm_cache, BGM_DIR, track_id, false)
	if stream == null:
		return
	if stop_current_bgm:
		stop_bgm(0.35)
	_stinger_player.stop()
	_stinger_player.stream = stream
	_stinger_player.volume_db = volume_db
	_stinger_player.pitch_scale = 1.0
	_stinger_player.play()


# ==============================================================================
# 4. STREAM LOADER (Supports .wav, .ogg, .mp3; auto-loops BGM WAVs cleanly)
# ==============================================================================
func _load_stream(cache: Dictionary, dir_path: String, clip_id: String, should_loop: bool) -> AudioStream:
	var key: String = "%s_%s" % [clip_id, "loop" if should_loop else "once"]
	if cache.has(key):
		return cache[key] as AudioStream

	var resolved_path: String = ""
	for ext in EXTENSIONS:
		var candidate: String = dir_path + clip_id + ext
		if ResourceLoader.exists(candidate):
			resolved_path = candidate
			break

	if resolved_path.is_empty():
		return null

	var res: Resource = load(resolved_path)
	if not (res is AudioStream):
		return null

	var stream: AudioStream = res.duplicate() as AudioStream
	if should_loop:
		if stream is AudioStreamWAV:
			var wav: AudioStreamWAV = stream as AudioStreamWAV
			wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
			wav.loop_begin = 0
			if wav.loop_end <= 0:
				wav.loop_end = int(round(wav.get_length() * float(wav.mix_rate)))
		elif stream is AudioStreamOggVorbis:
			(stream as AudioStreamOggVorbis).loop = true
		elif stream is AudioStreamMP3:
			(stream as AudioStreamMP3).loop = true

	cache[key] = stream
	return stream
