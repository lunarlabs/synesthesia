shader_type spatial;

uniform vec3 instrument_color: source_color = vec3(1., 0., 0.);

global uniform float beat;

void fragment() {
	bool on_beat = mod(beat, 2.) < 1.;
	
	ALBEDO = instrument_color;
	ROUGHNESS = 0.34;
	EMISSION = instrument_color * 5.;
	ALPHA = on_beat ? 1. : 0.15;
}

//void light() {
//	// Called for every pixel for every light affecting the material.
//	// Uncomment to replace the default light processing function with this one.
//}
