shader_type spatial;
render_mode blend_mix, depth_draw_opaque, depth_test_default, cull_back, diffuse_lambert, specular_schlick_ggx;

group_uniforms Colors_And_Emission;
uniform vec3 off_color : source_color = vec3(0.02, 0.02, 0.04);
uniform vec3 on_color : source_color = vec3(0.2, 0.9, 1.0);
uniform vec3 peak_color : source_color = vec3(1.0, 0.3, 0.85);
uniform float peak_band_width : hint_range(0.0, 0.25, 0.005) = 0.04;
uniform float emission_strength : hint_range(0.0, 16.0, 0.1) = 1.5;

group_uniforms Surface_Material;
uniform vec3 base_albedo : source_color = vec3(0.05);
uniform float roughness : hint_range(0.0, 1.0, 0.01) = 0.5;
uniform float metallic : hint_range(0.0, 1.0, 0.01) = 0.0;

group_uniforms Signal_Shaping;
uniform float gain : hint_range(0.0, 5.0, 0.01) = 1.0;
uniform float noise_floor : hint_range(0.0, 0.5, 0.005) = 0.01;
uniform float curve_power : hint_range(0.1, 4.0, 0.05) = 1.0;
uniform float edge_softness : hint_range(0.0, 4.0, 0.05) = 1.0;

group_uniforms Layout_And_Segments;
uniform vec2 uv_scale = vec2(1.0, 1.0);
uniform vec2 uv_offset = vec2(0.0, 0.0);
uniform bool flip_x = false;
uniform bool invert_y = false;
uniform bool mirror_from_center = false;
uniform int segment_count : hint_range(0, 64, 1) = 0; // 0 = continuous
uniform float segment_gap : hint_range(0.0, 0.8, 0.01) = 0.15;

global uniform sampler2D viz : source_color, hint_default_black, filter_nearest;

float sample_channel(vec4 s, int idx) {
    if (idx == 1) return s.g;
    if (idx == 2) return s.b;
    if (idx == 3) return s.a;
    return s.r;
}

uniform int channel_index : hint_range(0, 3, 1) = 0;

void fragment() {
    vec2 uv = UV * uv_scale + uv_offset;
    if (flip_x) {
        uv.x = 1.0 - uv.x;
    }

    float raw_val = sample_channel(texture(viz, vec2(uv.x, UV.y)), channel_index);
    float gated = max(0.0, raw_val - noise_floor) / max(1e-5, 1.0 - noise_floor);
    float val = clamp(pow(gated * gain, curve_power), 0.0, 1.0);

    float meter_pos = invert_y ? uv.y : (1.0 - uv.y);
    if (mirror_from_center) {
        meter_pos = abs(meter_pos - 0.5) * 2.0;
    }

    float seg_mask = 1.0;
    if (segment_count > 0) {
        float scaled_y = meter_pos * float(segment_count);
        float cell_idx = floor(scaled_y);
        float cell_frac = fract(scaled_y);
        meter_pos = (cell_idx + 0.5) / float(segment_count);
        seg_mask = step(segment_gap * 0.5, cell_frac) * step(cell_frac, 1.0 - segment_gap * 0.5);
    }

    float aa = fwidth(meter_pos) * max(edge_softness, 0.0);
    float mask = smoothstep(val - aa, val + aa, meter_pos);

    float tip_factor = 1.0 - smoothstep(0.0, max(peak_band_width, 1e-4), abs(meter_pos - val));
    vec3 active_col = mix(on_color, peak_color, tip_factor * step(0.001, val));

    ALBEDO = base_albedo;
	ALPHA = 1.;
    ROUGHNESS = roughness;
    METALLIC = metallic;
    EMISSION = mix(active_col, off_color, mask) * seg_mask * emission_strength;
}