extends Area2D

## The way out of a level built in the Level Editor.
##
## A campaign level leaves through a bare zone -- see level_exit.gd -- which works
## because its levels were laid out around a known exit. A level still being built
## has to show its author where the exit is, so this one draws itself: a purple
## black hole (sprites/portal_black_hole.png, cut from the reference art) whose
## swirl turns around a dark centre, with stars twinkling around it. Walking into
## it pulls the mole through and reports the finish.
##
## It never decides where to go. Stepping into it is reported, and the level
## editor -- the only thing that ever places one -- ends the playtest with it.

signal entered(portal: Area2D)

## Wide enough to walk into without pixel-hunting: a little over one tile.
const RADIUS := 40.0
const BLACK_HOLE := preload("res://sprites/portal_black_hole.png")
## How far the art reaches past the walk-in radius. The dark hole is about 0.385
## of the texture's radius, so at this size it fills the RADIUS circle.
const ART_RADIUS := RADIUS * 2.4
## The purple of the swirl's bright edge, for the burst ring and the stars' glow.
const RIM := Color(0.72, 0.45, 1.0)
const STAR := Color(1.0, 0.96, 1.0)
const STARS := 7
## Radians per second. The swirl's arms curl inward anticlockwise, so it turns
## that way to read as falling in.
const TURN_SPEED := -0.45
const PULSE_SPEED := 2.2
## How long the mole takes to be pulled through the ring and vanish.
const ABSORB_TIME := 0.7

var _time := 0.0
var _armed := false
var _entered := false
## 0 while idle, 1 once the mole has been pulled all the way in. The rings, the
## core and the orbiting shards all read from this, so one tween drives the whole
## entering animation.
var _absorb := 0.0
var _absorbing := false

func _ready() -> void:
	# Portals keep turning while the Level Editor holds everything else still, so
	# the exit reads as a living thing even before a playtest starts.
	add_to_group("level_portal")
	body_entered.connect(_on_body_entered)
	body_exited.connect(_on_body_exited)
	_arm_after_settle()

## Ignore the mole if the playtest starts with it already standing in the portal,
## which happens when the spawn marker is moved onto one. As with a campaign exit,
## the portal only opens for a mole that leaves and deliberately walks back in.
func _arm_after_settle() -> void:
	await get_tree().physics_frame
	await get_tree().physics_frame
	_armed = not _mole_overlapping()

func _mole_overlapping() -> bool:
	for body in get_overlapping_bodies():
		if body.is_in_group("mole"):
			return true
	return false

## Walking out of a portal that was shut for the mole re-opens it, so moving the
## spawn marker onto one costs the author a step out and back rather than the exit.
func _on_body_exited(body: Node) -> void:
	if body.is_in_group("mole"):
		_armed = true

func _on_body_entered(body: Node) -> void:
	if _entered or not _armed or not body.is_in_group("mole"):
		return
	_entered = true
	entered.emit(self)

## Pulls the mole into the ring: it is drawn toward the centre, spun, shrunk and
## faded out while the portal brightens and throws a burst ring. Awaiting this is
## what gives the completion screen a proper beat before it appears.
func play_enter_animation(body: Node) -> void:
	if _absorbing:
		return
	_absorbing = true
	_entered = true

	var target := body as Node2D
	var tween := create_tween()
	tween.set_parallel(true)
	tween.tween_property(self, "_absorb", 1.0, ABSORB_TIME) \
			.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)

	if is_instance_valid(target):
		# Stop the mole where it is before moving it, so gravity and input cannot
		# fight the tween on the way in.
		if target is CharacterBody2D:
			(target as CharacterBody2D).velocity = Vector2.ZERO
			target.set_physics_process(false)
		target.z_index = 20
		tween.tween_property(target, "global_position", global_position, ABSORB_TIME) \
				.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
		tween.tween_property(target, "scale", target.scale * 0.05, ABSORB_TIME) \
				.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
		tween.tween_property(target, "rotation", target.rotation + TAU * 1.5, ABSORB_TIME) \
				.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
		tween.tween_property(target, "modulate:a", 0.0, ABSORB_TIME * 0.55) \
				.set_delay(ABSORB_TIME * 0.45)

	await tween.finished
	if is_instance_valid(target):
		target.visible = false

	# Leave the burst ring on screen for a moment before the completion screen
	# takes over, so the portal is seen to swallow the mole rather than cut away.
	await get_tree().create_timer(0.12).timeout

## A still of the portal, for the editor's palette. The button that places a portal
## wears the same ring the portal draws in the world, so the two are unmistakably
## the same thing -- and generating it from the same constants keeps the colours in
## one place.
static func icon(size: int) -> Texture2D:
	var image := BLACK_HOLE.get_image()
	if image == null:
		return BLACK_HOLE
	image = image.duplicate()
	if image.is_compressed():
		image.decompress()
	image.resize(size, size, Image.INTERPOLATE_LANCZOS)
	return ImageTexture.create_from_image(image)

## The ring turns for as long as the portal is running. Edit mode keeps portals
## processing on purpose (see level_editor.gd::_freeze_entity), so the shards spin
## while a level is being built as well as during its playtest.
func _process(delta: float) -> void:
	_time += delta
	queue_redraw()

func _draw() -> void:
	var pulse := 0.5 + 0.5 * sin(_time * PULSE_SPEED)
	var pull := _absorb
	# The swirl speeds up and swells a little as it swallows the mole.
	var spin := _time * TURN_SPEED * (1.0 + pull * 5.0)
	var radius := ART_RADIUS * (1.0 + 0.02 * pulse + 0.12 * pull)
	# The art itself, turning. A second, larger and fainter copy turning faster
	# on top makes the clouds slide over one another, so it swirls rather than
	# spinning like a picture on a plate.
	_draw_black_hole(spin, radius, Color.WHITE)
	_draw_black_hole(spin * 1.7 + 1.3, radius * 1.06, Color(1.0, 1.0, 1.0, 0.35 + 0.1 * pulse))
	# Keep the centre solid black under the moving layers, like the reference.
	draw_circle(Vector2.ZERO, RADIUS * 0.86, Color(0.0, 0.0, 0.0, 0.92))
	_stars(pull)
	# A single ring thrown outward as the mole disappears through the middle.
	if pull > 0.0:
		var burst_radius := RADIUS * (0.35 + 1.6 * pull)
		var burst_alpha := 1.0 - pull
		draw_arc(Vector2.ZERO, burst_radius, 0.0, TAU, 64,
				Color(RIM.r, RIM.g, RIM.b, burst_alpha), 3.0 + 5.0 * burst_alpha, true)


func _draw_black_hole(angle: float, radius: float, tint: Color) -> void:
	draw_set_transform(Vector2.ZERO, angle, Vector2.ONE)
	draw_texture_rect(BLACK_HOLE, Rect2(-radius, -radius, radius * 2.0, radius * 2.0), false, tint)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


## Four-point stars scattered through the swirl, each twinkling on its own beat
## and slowly drawn round with it. They are pulled into the hole with the mole.
func _stars(pull: float) -> void:
	for i in STARS:
		var star_seed := float(i) * 2.399
		var orbit := ART_RADIUS * (0.5 + 0.38 * fposmod(star_seed * 0.618, 1.0)) * (1.0 - pull * 0.8)
		var angle := star_seed + _time * TURN_SPEED * 0.6 * (1.0 + pull * 5.0)
		var centre := Vector2(cos(angle), sin(angle)) * orbit
		var twinkle := maxf(0.0, sin(_time * (1.6 + 0.4 * float(i % 3)) + star_seed * 3.0))
		var size := 3.0 + 7.0 * twinkle
		var colour := Color(STAR.r, STAR.g, STAR.b, 0.25 + 0.75 * twinkle)
		draw_circle(centre, size * 0.45, Color(RIM.r, RIM.g, RIM.b, 0.25 * twinkle))
		draw_line(centre - Vector2(size, 0.0), centre + Vector2(size, 0.0), colour, 1.5, true)
		draw_line(centre - Vector2(0.0, size), centre + Vector2(0.0, size), colour, 1.5, true)
		draw_circle(centre, 1.6, colour)
