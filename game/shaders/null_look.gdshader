shader_type spatial;
render_mode cull_disabled;  // 欠損の穴から、体の裏側が見えるように、両面を描く
// 未観測 (NULL) の見た目。身体の大部分は実体のまま残し、局所的に「欠損 (透過)」と「点群化」が起きる。
// 元の素材 (色、テクスチャ、粗さ、発光) は引き継ぐので、どのモデル (人型、動物型) にも使える。
// 場所の決め方: 3 次元のノイズの値で、体を 3 つに分ける。
//   値が低い所 → 欠損 (描かない)。その少し上 → 点群化 (点のように、ばらばらに残る)。それより上 → そのまま
// amount (0〜1) が大きいほど、欠損と点群の範囲が広がる。0 でも壊れない (見た目は、元と同じ)。
// ノイズは、モデルの座標 (体につく) で作るので、体に沿って動く。ゆっくり流れて、ちらつく。

uniform sampler2D albedo_texture : source_color, filter_linear_mipmap, repeat_enable, hint_default_white;
uniform vec4 albedo : source_color = vec4(1.0);
uniform float roughness : hint_range(0.0, 1.0) = 0.5;
uniform float metallic : hint_range(0.0, 1.0) = 0.0;
uniform vec3 emission_color : source_color = vec3(0.0);
uniform float emission_energy = 1.0;

uniform float amount : hint_range(0.0, 1.0) = 0.5;  // 未観測の度合い
uniform float seed = 0.0;  // 個体ごとの違い (穴の場所が、個体でずれる)
uniform float hole_scale = 2.2;  // ノイズの細かさ (1 m あたりの周期)。大きいと、穴が小さく、多くなる
uniform float drift = 0.25;  // ノイズが流れる速さ (m/秒)
uniform float dot_density = 28.0;  // 点群の細かさ (1 m あたりの点の数)
uniform float dot_radius = 0.34;  // 点の大きさ (1 つの区画の大きさに対する割合)
uniform float dot_blink = 5.0;  // 点が入れ替わる速さ (回/秒)
uniform vec3 edge_color : source_color = vec3(0.45, 0.85, 1.0);  // 欠損の縁と、点の光
uniform float edge_glow = 0.9;
// amount = 1 の時に、欠損と点群になる境目 (ノイズの値)。ノイズは、おおよそ 0.5 を中心に、0.2〜0.8 に広がる
uniform float hole_limit = 0.30;
uniform float point_limit = 0.43;
uniform float edge_width = 0.05;  // 点群の上側の、縁が光る幅 (ノイズの値)

varying vec3 local_pos;

float hash13(vec3 p) {
	p = fract(p * 0.1031);
	p += dot(p, p.zyx + 31.32);
	return fract((p.x + p.y) * p.z);
}

float value_noise(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float x00 = mix(hash13(i), hash13(i + vec3(1.0, 0.0, 0.0)), f.x);
	float x10 = mix(hash13(i + vec3(0.0, 1.0, 0.0)), hash13(i + vec3(1.0, 1.0, 0.0)), f.x);
	float x01 = mix(hash13(i + vec3(0.0, 0.0, 1.0)), hash13(i + vec3(1.0, 0.0, 1.0)), f.x);
	float x11 = mix(hash13(i + vec3(0.0, 1.0, 1.0)), hash13(i + vec3(1.0, 1.0, 1.0)), f.x);
	return mix(mix(x00, x10, f.y), mix(x01, x11, f.y), f.z);
}

void vertex() {
	local_pos = VERTEX;  // スキンの動きを、反映した後の、モデルの座標
}

void fragment() {
	vec4 base = texture(albedo_texture, UV) * albedo;
	float a = clamp(amount, 0.0, 1.0);

	vec3 p = local_pos * hole_scale + vec3(seed * 17.0, seed * 5.0, seed * 11.0) + vec3(0.0, TIME * drift, 0.0);
	float n = value_noise(p) * 0.65 + value_noise(p * 2.3) * 0.35;

	float hole = hole_limit * a;
	float points = point_limit * a;
	float glow = 0.0;
	if (a > 0.0) {
		if (n < hole) {
			discard;  // 欠損: 描かない (透けて、向こうが見える)
		} else if (n < points) {
			// 点群化: 小さな点だけが残る。点は、一定の間隔の格子の中心に出て、ときどき消える
			vec3 g = local_pos * dot_density;
			vec3 cell = floor(g) + 0.5;
			float on = step(0.35, hash13(cell + vec3(seed * 3.0) + floor(TIME * dot_blink)));
			if (length(g - cell) > dot_radius || on < 0.5) {
				discard;
			}
			glow = 1.0;
		} else {
			glow = 1.0 - smoothstep(points, points + edge_width, n);  // 点群のすぐ上の、実体の縁
		}
	}

	ALBEDO = base.rgb;
	ROUGHNESS = roughness;
	METALLIC = metallic;
	EMISSION = emission_color * emission_energy + edge_color * edge_glow * glow;
}
