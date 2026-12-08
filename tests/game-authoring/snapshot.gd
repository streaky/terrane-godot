extends SceneTree

# Observe Godot's parsed data rather than testing a writer's choice of spacing,
# load_steps, subresource IDs, or property declaration order.
func value(v: Variant) -> Variant:
	if v is Resource and not v.resource_path.is_empty() and not v.resource_path.contains("::"):
		return ["file", v.resource_path]
	if v is Object:
		var properties := {}
		for p in v.get_property_list():
			if p.usage & PROPERTY_USAGE_STORAGE and p.name not in [&"resource_path", &"resource_scene_unique_id"]:
				properties[p.name] = value(v.get(p.name))
		return [v.get_class(), properties]
	if v is Dictionary:
		var entries := {}
		for k in v:
			entries[var_to_str(k)] = value(v[k])
		return ["Dictionary", entries]
	if v is Array:
		return v.map(value)
	return var_to_str(v)

func snapshot(path: String) -> Variant:
	if path.ends_with(".gdextension") or path.ends_with("project.godot"):
		var config := ConfigFile.new()
		if config.load(path) != OK:
			return null
		var sections := {}
		for section in config.get_sections():
			var properties := {}
			for key in config.get_section_keys(section):
				properties[key] = value(config.get_value(section, key))
			sections[section] = properties
		return sections
	var resource := load(path)
	if not resource:
		return null
	if not resource is PackedScene:
		var properties := {}
		for p in resource.get_property_list():
			if p.usage & PROPERTY_USAGE_STORAGE and p.name not in [&"resource_path", &"resource_scene_unique_id"]:
				properties[p.name] = value(resource.get(p.name))
		return [resource.get_class(), properties]
	var s: SceneState = resource.get_state()
	var nodes := []
	for i in s.get_node_count():
		var props := {}
		for j in s.get_node_property_count(i):
			props[s.get_node_property_name(i, j)] = value(s.get_node_property_value(i, j))
		nodes.append([str(s.get_node_path(i)), str(s.get_node_type(i)), value(s.get_node_instance(i)), props, value(s.get_node_groups(i))])
	# Only callbacks on the same emitter and signal have a shared order.
	var connections := {}
	for i in s.get_connection_count():
		var emitter := JSON.stringify([str(s.get_connection_source(i)), str(s.get_connection_signal(i))])
		if not connections.has(emitter):
			connections[emitter] = []
		connections[emitter].append([str(s.get_connection_target(i)), str(s.get_connection_method(i)), s.get_connection_flags(i), value(s.get_connection_binds(i)), s.get_connection_unbinds(i)])
	return [nodes, connections]

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var result := {}
	for i in range(1, args.size()):
		var path := args[i]
		result[path] = snapshot("res://" + path)
		if result[path] == null:
			printerr("Could not inspect ", path)
			quit(1)
			return
	var out := FileAccess.open(args[0], FileAccess.WRITE)
	out.store_string(JSON.stringify(result))
	out.close()
	quit()
