class_name NullLook
extends RefCounted
# 未観測 (NULL) の見た目を、モデルに付ける。身体の大部分は実体のまま、局所的に、欠損 (透過) と点群化が起きる (shaders/null_look.gdshader)。
# モデルの中の、MeshInstance3D の素材 (StandardMaterial3D) を、元の色・テクスチャ・発光を引き継いだ、専用の素材へ差し替える。
# 人型にも動物型にも、そのまま使える (骨格やアニメーションには、触らない)。元の素材は、メッシュのメタデータに残すので、clear で戻せる。
# 使い方:
#   NullLook.apply(モデルのノード, 0.6, 個体の番号)   … 0.6 の度合いで付ける (0〜1)。0 以下は、元に戻す
#   NullLook.clear(モデルのノード)                   … 元の素材に戻す
# 引き継ぐのは、基本色 (色とテクスチャ)、粗さ、金属、発光 (色と強さ) だけ。法線マップ、粗さ・金属のテクスチャ、発光のテクスチャ、
#   UV の拡大・ずらし、頂点カラー、透明 (アルファ) は、引き継がない (これらを使うモデルは、見た目が変わる。必要になったら足す)。
# メッシュ全体の上書き素材 (material_override) は、面ごとの上書きより優先されるので、StandardMaterial3D なら、そちらを差し替える (clear で戻す)。
#   それ以外の素材 (ShaderMaterial など) は、触らない。
# apply のあとで、ほかのコードが素材を上書きすると、clear は、その素材を、元の素材で上書きする (apply と clear の間に、素材を変えないこと)。
# 面の番号で記録するので、apply のあとに、メッシュ (mesh) を差し替えると、clear は、正しく戻せない

const SHADER_PATH := "res://shaders/null_look.gdshader"
const META_ORIGINAL := "null_look_original"  # メッシュのメタデータ。差し替える前の、面ごとの上書き素材 ({面の番号: 素材 or null})
const META_OVERRIDE := "null_look_override"  # メッシュのメタデータ。差し替える前の、メッシュ全体の上書き素材 (material_override)

static var _shader: Shader


# root の下の、全てのメッシュに付ける。amount は 0〜1 (0 以下は、元に戻す)。seed_value は個体の違い (穴の場所がずれる)。
# 付けた (または、度合いを更新した) 面の数を返す。専用の素材に直せない面 (StandardMaterial3D 以外) は、そのまま
static func apply(root: Node, amount: float, seed_value: float = 0.0) -> int:
	if root == null:
		return 0
	if is_nan(amount) or amount <= 0.0:
		clear(root)
		return 0
	var degree := minf(amount, 1.0)
	var count := 0
	for mesh: MeshInstance3D in root.find_children("*", "MeshInstance3D", true, false):
		if mesh.mesh == null:
			continue
		if mesh.material_override != null:
			# メッシュ全体の上書きがあると、面ごとの素材は、描画に使われない。全体の上書きの方を、専用の素材にする
			var whole := mesh.material_override
			if not _is_null_look(whole):
				if not (whole is StandardMaterial3D):
					continue  # 専用にできない (ShaderMaterial など)。そのまま
				mesh.set_meta(META_OVERRIDE, whole)
				whole = _make_material(whole)
				mesh.material_override = whole
			(whole as ShaderMaterial).set_shader_parameter("amount", degree)
			(whole as ShaderMaterial).set_shader_parameter("seed", seed_value)
			count += mesh.mesh.get_surface_count()
			continue
		for surface in mesh.mesh.get_surface_count():
			var current := mesh.get_surface_override_material(surface)
			if not _is_null_look(current):
				var source := mesh.get_active_material(surface)
				if not (source is StandardMaterial3D):
					continue
				var originals: Dictionary = mesh.get_meta(META_ORIGINAL, {})
				originals[surface] = current  # 差し替える前の上書き素材 (なければ null)
				mesh.set_meta(META_ORIGINAL, originals)
				current = _make_material(source)
				mesh.set_surface_override_material(surface, current)
			(current as ShaderMaterial).set_shader_parameter("amount", degree)
			(current as ShaderMaterial).set_shader_parameter("seed", seed_value)
			count += 1
	return count


# 元の素材に戻す。付けていないメッシュには、何もしない
static func clear(root: Node) -> void:
	if root == null:
		return
	for mesh: MeshInstance3D in root.find_children("*", "MeshInstance3D", true, false):
		if mesh.has_meta(META_OVERRIDE):
			mesh.material_override = mesh.get_meta(META_OVERRIDE)
			mesh.remove_meta(META_OVERRIDE)
		if not mesh.has_meta(META_ORIGINAL):
			continue
		var originals: Dictionary = mesh.get_meta(META_ORIGINAL)
		for surface: int in originals:
			if surface < mesh.get_surface_override_material_count():
				mesh.set_surface_override_material(surface, originals[surface])
		mesh.remove_meta(META_ORIGINAL)


# material が、この見た目の素材か
static func _is_null_look(material: Material) -> bool:
	return material is ShaderMaterial and (material as ShaderMaterial).shader == _get_shader()


static func _get_shader() -> Shader:
	if _shader == null:
		_shader = load(SHADER_PATH)
	return _shader


# 元の素材 (色、テクスチャ、粗さ、金属、発光) を引き継いだ、専用の素材を作る
static func _make_material(source: StandardMaterial3D) -> ShaderMaterial:
	var material := ShaderMaterial.new()
	material.shader = _get_shader()
	if source.albedo_texture != null:
		material.set_shader_parameter("albedo_texture", source.albedo_texture)
	material.set_shader_parameter("albedo", source.albedo_color)
	material.set_shader_parameter("roughness", source.roughness)
	material.set_shader_parameter("metallic", source.metallic)
	if source.emission_enabled:
		material.set_shader_parameter("emission_color", source.emission)  # Color のまま渡す (色空間の変換が、合う)
		material.set_shader_parameter("emission_energy", source.emission_energy_multiplier)
	return material
