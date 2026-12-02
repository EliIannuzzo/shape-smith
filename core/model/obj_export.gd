extends RefCounted
## Wavefront OBJ export, for texturing a shape in another tool (3D Coat,
## Blender, Substance Painter).
##
## The model is written in its rest pose, in blocks (16 shape units = 1 unit),
## Y up. Each element is an object; each face a quad with its own UVs, so the
## UV layout is exactly the shape's: a texture painted on the OBJ lines up when
## linked back in the Texture Manager. Faces use one material per texture ID,
## and the MTL file points each material at an image written beside the OBJ.

const Geometry = preload("res://core/model/shape_geometry.gd")
const CONTROLLER_KEY := "shapesmithController"


## {"obj": String, "mtl": String, "materials": [texture IDs used], "elements": int,
## "faces": int}. `mtl_name` is the MTL file the OBJ refers to; `images` maps a
## texture ID to the image file name its material should use ("" for none).
## `uv_size` gives a texture ID's UV size (the shape's texture size for it).
static func build(data: Dictionary, uv_size: Callable, mtl_name: String, images: Dictionary, source_name := "") -> Dictionary:
	var obj: PackedStringArray = ["# Exported by ShapeSmith" + (" from " + source_name if not source_name.is_empty() else ""),
		"# Units: blocks (16 shape units). Y up. One object per element.", "mtllib " + mtl_name, ""]
	var state := {"vertex": 1, "elements": 0, "faces": 0, "materials": [], "names": {}}
	var elements: Array = data.get("elements", []) if data.get("elements") is Array else []
	var worlds := rest_worlds(elements)
	for i in range(elements.size()):
		if elements[i] is Dictionary and elements[i].get(CONTROLLER_KEY, false) != true:
			_element(elements[i], str(i), worlds, uv_size, obj, state)
	var mtl: PackedStringArray = ["# Exported by ShapeSmith", ""]
	for id in state.materials:
		mtl.append("newmtl " + _material_name(id))
		mtl.append_array(["Ka 1 1 1", "Kd 1 1 1", "Ks 0 0 0", "d 1", "illum 1"])
		var image: String = images.get(id, "")
		if not image.is_empty():
			mtl.append("map_Kd " + image)
		mtl.append("")
	return {"obj": "\n".join(obj) + "\n", "mtl": "\n".join(mtl) + "\n", "materials": state.materials, "elements": state.elements, "faces": state.faces}


## Every element's rest transform in the model, by its path of indices ("0/2").
## A root with a stepParentName hangs under that element of this shape, as the
## game, VSMC2 and the viewport place it (the seraph's eyes on its head).
static func rest_worlds(elements: Array) -> Dictionary:
	var paths := {}
	for i in range(elements.size()):
		_index_names(elements[i], str(i), paths)
	var worlds := {}
	var waiting: Array = range(elements.size()).filter(func(i): return elements[i] is Dictionary)
	# Step parents can chain; place roots as their step parents get placed.
	while not waiting.is_empty():
		var placed: Array = []
		for i in waiting:
			var target := str(paths.get(str(elements[i].get("stepParentName", "")).to_lower(), ""))
			if target == str(i) or target.begins_with(str(i) + "/"):
				target = ""
			if target.is_empty() or worlds.has(target):
				_place(elements[i], str(i), worlds.get(target, Transform3D.IDENTITY), worlds)
				placed.append(i)
		if placed.is_empty():
			# A loop of step parents: leave the rest where their files put them.
			for i in waiting:
				_place(elements[i], str(i), Transform3D.IDENTITY, worlds)
			break
		waiting = waiting.filter(func(i): return not i in placed)
	return worlds


static func _index_names(element: Variant, path: String, paths: Dictionary) -> void:
	if not element is Dictionary:
		return
	var key := str(element.get("name", "")).to_lower()
	if not key.is_empty() and not paths.has(key):
		paths[key] = path
	var children: Variant = element.get("children", [])
	for i in range((children as Array).size() if children is Array else 0):
		_index_names(children[i], path + "/" + str(i), paths)


static func _place(element: Dictionary, path: String, parent: Transform3D, worlds: Dictionary) -> void:
	var world := parent * rest_transform(element)
	worlds[path] = world
	var children: Variant = element.get("children", [])
	for i in range((children as Array).size() if children is Array else 0):
		if children[i] is Dictionary:
			_place(children[i], path + "/" + str(i), world, worlds)


## The element's transform in its parent's frame at rest, as the game builds
## it (animation version 0, no keys): pivot, rotation, scale, from corner.
static func rest_transform(source: Dictionary) -> Transform3D:
	var start := _vector(source.get("from")) / 16.0
	var pivot := _vector(source.get("rotationOrigin")) / 16.0
	var degrees := Vector3(_number(source.get("rotationX")), _number(source.get("rotationY")), _number(source.get("rotationZ")))
	var scale := Vector3(_number(source.get("scaleX"), 1.0), _number(source.get("scaleY"), 1.0), _number(source.get("scaleZ"), 1.0))
	var rotation := Basis(Vector3.RIGHT, deg_to_rad(degrees.x)) * Basis(Vector3.UP, deg_to_rad(degrees.y)) * Basis(Vector3.BACK, deg_to_rad(degrees.z))
	var basis := rotation * Basis.from_scale(scale)
	return Transform3D(basis, pivot + basis * (start - pivot))


static func _element(source: Dictionary, path: String, worlds: Dictionary, uv_size: Callable, obj: PackedStringArray, state: Dictionary) -> void:
	var world: Transform3D = worlds.get(path, rest_transform(source))
	var size := (_vector(source.get("to")) - _vector(source.get("from"))) / 16.0
	var corners: Array = Geometry.corners(size)
	var normal_basis := world.basis.inverse().transposed()
	# A mirrored element (negative scale) turns its faces inside out: reverse them.
	var reflected := world.basis.determinant() < 0.0
	var faces: Variant = source.get("faces", {})
	var lines: PackedStringArray = []
	for index in range(6):
		var face: Variant = faces.get(Geometry.FACES[index]) if faces is Dictionary else null
		if not face is Dictionary or face.get("enabled", true) == false:
			continue
		var points: Array = corners[index].map(func(corner: Vector3): return world * corner)
		var normal: Vector3 = normal_basis * Geometry.NORMALS[index]
		# A flat box's side faces have no area: nothing to paint.
		if ((points[2] - points[0]) as Vector3).cross(points[3] - points[1]).length() < 0.0000001 or normal.length() < 0.0000001:
			continue
		normal = normal.normalized()
		var id := str(face.get("texture", "")).trim_prefix("#")
		var dimensions: Vector2 = uv_size.call(id) if uv_size.is_valid() else Vector2(16, 16)
		dimensions = Vector2(maxf(dimensions.x, 0.0001), maxf(dimensions.y, 0.0001))
		var uv := Geometry.face_uv(face, dimensions)
		var coords := [Vector2(uv[0], uv[1]), Vector2(uv[0], uv[3]), Vector2(uv[2], uv[3]), Vector2(uv[2], uv[1])]
		if index == 5:
			coords = [Vector2(uv[2], uv[3]), Vector2(uv[2], uv[1]), Vector2(uv[0], uv[1]), Vector2(uv[0], uv[3])]
		var turns := posmod(roundi(float(face.get("rotation", 0)) / 90.0), 4)
		if not id in state.materials:
			state.materials.append(id)
		if state.get("material") != id:
			lines.append("usemtl " + _material_name(id))
			state.material = id
		for k in range(4):
			var p: Vector3 = points[k]
			lines.append("v %s %s %s" % [_n(p.x), _n(p.y), _n(p.z)])
		for k in range(4):
			var texel: Vector2 = coords[(k + turns) % 4]
			# OBJ's V runs up from the bottom of the image.
			lines.append("vt %s %s" % [_n(texel.x / dimensions.x), _n(1.0 - texel.y / dimensions.y)])
		lines.append("vn %s %s %s" % [_n(normal.x), _n(normal.y), _n(normal.z)])
		var first: int = state.vertex
		# One normal per face, written in face order.
		var normal_index: int = state.faces + 1
		var order := [3, 2, 1, 0] if reflected else [0, 1, 2, 3]
		var refs: PackedStringArray = []
		for k in order:
			refs.append("%d/%d/%d" % [first + k, first + k, normal_index])
		lines.append("f " + " ".join(refs))
		state.vertex += 4
		state.faces += 1
	if not lines.is_empty():
		# Each object names its material again, for tools that reset it per object.
		if not lines[0].begins_with("usemtl "):
			lines.insert(0, "usemtl " + _material_name(str(state.material)))
		obj.append("o " + _object_name(str(source.get("name", "element")), state))
		obj.append("s off")
		obj.append_array(lines)
		obj.append("")
		state.elements += 1
	var children: Variant = source.get("children", [])
	for i in range((children as Array).size() if children is Array else 0):
		if children[i] is Dictionary:
			_element(children[i], path + "/" + str(i), worlds, uv_size, obj, state)


## Element names as OBJ object names: no spaces, unique.
static func _object_name(name_value: String, state: Dictionary) -> String:
	var base := name_value.strip_edges().replace(" ", "_")
	if base.is_empty():
		base = "element"
	var count: int = state.names.get(base, 0)
	state.names[base] = count + 1
	return base if count == 0 else "%s_%d" % [base, count + 1]


static func _material_name(id: String) -> String:
	return id.replace(" ", "_") if not id.is_empty() else "untextured"


static func _n(value: float) -> String:
	var text := String.num(value, 6)
	return "0" if text == "-0" else text


static func _vector(value: Variant) -> Vector3:
	return Vector3(_number(value[0]), _number(value[1]), _number(value[2])) if value is Array and value.size() == 3 else Vector3.ZERO


static func _number(value: Variant, fallback := 0.0) -> float:
	return float(value) if (value is float or value is int) and is_finite(float(value)) else fallback
