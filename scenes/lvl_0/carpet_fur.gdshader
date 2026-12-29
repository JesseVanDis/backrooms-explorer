shader_type spatial;

uniform vec3 base_color : source_color = vec3(0.38, 0.33, 0.19);
uniform float color_fade: hint_range(-2.0, 8.0) = 0.6;
uniform vec3 skew = vec3(3.0, 0.4, -1.73);
// Fur height at height_full_distance and beyond.
uniform float height: hint_range(0.001, 1.0) = 0.03;
// Fur height at the global origin.
// Horizontal distance from the global origin (in meters) at which the fur reaches its full height.
uniform float min_height: hint_range(-1.0, 1.0) = 0.3;
uniform float uv_rotation : hint_range(-3.14159, 3.14159) = 0.0;

const float height_at_origin_multiplier = 0.1;

varying float height_perc;
varying vec2 rotated_uv;

// Scales the fur height by world position, so the carpet is short around the global origin and grows
// linearly the further away you get. World space keeps the height continuous across tile borders.
void vertex() {
	height_perc = VERTEX.y;
	vec3 world_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float distance_perc = clamp(length(world_position.xz) * 0.1, 0.0, 1.0);
	VERTEX.y = VERTEX.y * mix(min_height * height_at_origin_multiplier, height, distance_perc);

	float c = cos(uv_rotation);
	float s = sin(uv_rotation);
	mat2 rotation = mat2(vec2(c, -s), vec2(s,  c));
	rotated_uv = rotation * (UV - vec2(0.5)) + vec2(0.5);
	
}

//float hash21(vec2 p) {
    //p = fract(p * vec2(123.34, 456.21));
    //p += dot(p, p + 45.32);
    //return fract(p.x * p.y);
//}

float pseudo_random_2d(highp vec2 p)
{
	highp float h1x = 12.9989;
	highp float h1y = 13.1536;
	highp float h2 = 43758.54;
	return fract(sin(dot(p, vec2(h1x, h1y))) * h2);
}

float curve(float x, float k)
{
	return ((1.0/-(x+k)) * k + 1.0) * (k+1.0);
}

void fragment() {
	
	highp vec2 cells = rotated_uv * vec2(1000.0, 1000.0);
	highp vec2 cell_offset = skew.xy * curve(height_perc, skew.z);
	cells += cell_offset;
	highp vec2 cell_id = floor(cells);
	highp vec2 cell_uv = cells - cell_id;
	
	float cell_total_height = mix(min_height, 1.0, pseudo_random_2d(cell_id));
	float distance_from_top = cell_total_height - height_perc;
	float top_cutoff = min(1.0, curve(distance_from_top * 0.6, 0.05));

	vec2 cell_normal = (cell_uv * 2.0) - 1.0;
	float cell_dist_sq_from_center_2d = dot(cell_normal, cell_normal);
	
	float alpha = height_perc;
	if (cell_dist_sq_from_center_2d > top_cutoff * 1.6)
	{
		alpha = 1.0;
	}
	
	vec3 color = base_color * (vec3(mix(1.0, 1.0 + color_fade, height_perc)));// * rand;
	ALBEDO = color;
	//ALBEDO = vec3(0.0, 0.0, top_cutoff);
	ALPHA = cell_total_height;
	ALPHA_SCISSOR_THRESHOLD = alpha;
	NORMAL = normalize(mat3(VIEW_MATRIX) * vec3(0,1,0));
}