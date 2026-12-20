## One real scan of a photo with your Gemini key. Uses the network and may cost money; not part of CI.
## Run: godot --headless --path godot --script res://tests/live_scan.gd -- C:/path/photo.jpg [--refine]
## Prints labels and counts only.
extends SceneTree


func _init() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var image := Image.load_from_file(args[0]) if args.size() > 0 else null
	if image == null:
		print("LIVE SCAN FAILED: pass the path of a photo after --")
		quit(1)
		return
	var scanner := SceneScanner.new()
	scanner.core = ClassDB.instantiate("ProjectionCore")
	root.add_child(scanner)
	await process_frame
	var r := await scanner.scan(image)
	if not r.ok:
		print("LIVE SCAN FAILED: " + r.error)
		quit(1)
		return
	for o in r.objects:
		print("  %s (%d points)" % [o.label, o.outline.size()])
	print("%d objects" % r.objects.size())
	if "--refine" in args:
		var first: Dictionary = r.objects[0]
		var fine := await scanner.refine(image, first.label, first.outline)
		print("refine %s: %s" % [first.label, "%d points" % fine.outline.size() if fine.ok else fine.error])
		if not fine.ok:
			print("LIVE SCAN FAILED")
			quit(1)
			return
	print("LIVE SCAN PASSED")
	quit(0)
