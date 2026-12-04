uniform vec3 rain_roof_min = vec3(0.0);
uniform vec3 rain_roof_max = vec3(0.0);

bool rain_is_sheltered(vec3 world_pos) {
	return world_pos.y < rain_roof_max.y
		&& all(greaterThan(world_pos.xz, rain_roof_min.xz))
		&& all(lessThan(world_pos.xz, rain_roof_max.xz));
}
