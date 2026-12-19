class_name Fx
## Small throwaway visual effects (local only, never synced).


static func line(tree: SceneTree, from: Vector3, to: Vector3, color: Color, lifetime: float) -> void:
	var mesh := ImmediateMesh.new()
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = color
	mesh.surface_begin(Mesh.PRIMITIVE_LINES, mat)
	mesh.surface_add_vertex(from)
	mesh.surface_add_vertex(to)
	mesh.surface_end()
	var fx := MeshInstance3D.new()
	fx.mesh = mesh
	fx.top_level = true
	tree.current_scene.add_child(fx)
	tree.create_timer(lifetime).timeout.connect(fx.queue_free)
