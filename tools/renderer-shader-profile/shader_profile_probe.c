#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "renderer/shader_manifest.h"
#include "renderer/shader_normalizer.h"

static void json_string(const char *value)
{
	const unsigned char *cursor = (const unsigned char *)(value ? value : "");
	putchar('"');
	while (*cursor) {
		switch (*cursor) {
		case '"': fputs("\\\"", stdout); break;
		case '\\': fputs("\\\\", stdout); break;
		case '\b': fputs("\\b", stdout); break;
		case '\f': fputs("\\f", stdout); break;
		case '\n': fputs("\\n", stdout); break;
		case '\r': fputs("\\r", stdout); break;
		case '\t': fputs("\\t", stdout); break;
		default:
			if (*cursor < 0x20u) printf("\\u%04x", (unsigned int)*cursor);
			else putchar((int)*cursor);
			break;
		}
		++cursor;
	}
	putchar('"');
}

static const char *manifest_code_name(
	te4_renderer_shader_manifest_diagnostic_code code)
{
	switch (code) {
	case TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_SOURCE_LIMIT:
		return "source-limit";
	case TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_UNTERMINATED_COMMENT:
		return "unterminated-comment";
	case TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_PREPROCESSOR:
		return "preprocessor";
	case TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_UNSUPPORTED_CONDITIONAL:
		return "unsupported-conditional";
	case TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_EXPECTED_TYPE:
		return "expected-type";
	case TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_UNSUPPORTED_TYPE:
		return "unsupported-type";
	case TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_EXPECTED_NAME:
		return "expected-name";
	case TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_IDENTIFIER_LIMIT:
		return "identifier-limit";
	case TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_INVALID_ARRAY_LENGTH:
		return "invalid-array-length";
	case TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_UNSUPPORTED_INITIALIZER:
		return "unsupported-initializer";
	case TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_EXPECTED_SEPARATOR:
		return "expected-separator";
	case TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_DUPLICATE_UNIFORM:
		return "duplicate-uniform";
	case TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_CROSS_STAGE_MISMATCH:
		return "cross-stage-mismatch";
	case TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_RESERVED_IDENTIFIER:
		return "reserved-identifier";
	case TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_UNBALANCED_SCOPE:
		return "unbalanced-scope";
	case TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_RESOURCE_LIMIT:
		return "resource-limit";
	case TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_TARGET_LAYOUT:
		return "target-layout";
	default: return "none";
	}
}

static const char *normalizer_code_name(
	te4_renderer_shader_normalizer_diagnostic_code code)
{
	switch (code) {
	case TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_RESOURCE_LIMIT:
		return "resource-limit";
	case TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_RESERVED_IDENTIFIER:
		return "reserved-identifier";
	case TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_UNSUPPORTED_DIRECTIVE:
		return "unsupported-directive";
	case TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_UNSUPPORTED_EXTENSION:
		return "unsupported-extension";
	case TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_UNSUPPORTED_BUILTIN:
		return "unsupported-builtin";
	case TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_COORDINATE_GATE:
		return "coordinate-gate";
	case TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_INVALID_INTERFACE:
		return "invalid-interface";
	case TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_INTERFACE_MISMATCH:
		return "interface-mismatch";
	case TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_MISSING_MAIN:
		return "missing-main";
	case TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_UNSUPPORTED_SAMPLER_ARRAY:
		return "unsupported-sampler-array";
	case TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_INTERNAL_ABI_MISMATCH:
		return "internal-abi-mismatch";
	default: return "none";
	}
}

static char *read_source(const char *path, size_t *out_size)
{
	FILE *stream;
	long length;
	char *bytes;

	if (out_size) *out_size = 0;
	stream = fopen(path, "rb");
	if (!stream) return NULL;
	if (fseek(stream, 0, SEEK_END) != 0) {
		fclose(stream);
		return NULL;
	}
	length = ftell(stream);
	if (length <= 0 || (unsigned long)length >
		TE4_RENDERER_SHADER_MANIFEST_MAX_SOURCE_BYTES ||
		fseek(stream, 0, SEEK_SET) != 0) {
		fclose(stream);
		return NULL;
	}
	bytes = (char *)malloc((size_t)length + 1u);
	if (!bytes) {
		fclose(stream);
		return NULL;
	}
	if (fread(bytes, 1u, (size_t)length, stream) != (size_t)length) {
		free(bytes);
		fclose(stream);
		return NULL;
	}
	fclose(stream);
	bytes[length] = '\0';
	if (out_size) *out_size = (size_t)length;
	return bytes;
}

static int write_bytes(const char *path, const void *bytes, size_t byte_count)
{
	FILE *stream = fopen(path, "wb");
	int ok;

	if (!stream) return 0;
	ok = fwrite(bytes, 1u, byte_count, stream) == byte_count &&
		fflush(stream) == 0;
	if (fclose(stream) != 0) ok = 0;
	return ok;
}

static const char *stage_name(te4_renderer_shader_stage stage)
{
	return stage == TE4_RENDERER_SHADER_STAGE_VERTEX ? "vertex" : "fragment";
}

static const char *reflection_type_name(te4_renderer_shader_value_type type)
{
	switch (type) {
	case TE4_RENDERER_SHADER_VALUE_FLOAT: return "float";
	case TE4_RENDERER_SHADER_VALUE_VEC2: return "float2";
	case TE4_RENDERER_SHADER_VALUE_VEC3: return "float3";
	case TE4_RENDERER_SHADER_VALUE_VEC4: return "float4";
	default: return "unsupported";
	}
}

static const char *sampler_type_name(te4_renderer_shader_value_type type)
{
	switch (type) {
	case TE4_RENDERER_SHADER_VALUE_SAMPLER_2D: return "sampler2D";
	case TE4_RENDERER_SHADER_VALUE_SAMPLER_3D: return "sampler3D";
	default: return NULL;
	}
}

static void print_expected_interfaces(
	const te4_renderer_shader_normalized_program *program,
	te4_renderer_shader_stage stage,
	te4_renderer_shader_interface_direction direction)
{
	size_t index;
	int first = 1;

	putchar('[');
	for (index = 0;
		index < te4_renderer_shader_normalized_program_interface_target_count(
			program); ++index) {
		const te4_renderer_shader_interface_target_info *target =
			te4_renderer_shader_normalized_program_interface_target_at(program,
				index);
		if (!target || target->stage != stage ||
			target->direction != direction)
			continue;
		if (!first) putchar(',');
		fputs("{\"name\":", stdout);
		json_string(target->name);
		printf(",\"type\":\"%s\",\"location\":%u,\"generated\":%s}",
			reflection_type_name(target->type), target->location,
			target->generated ? "true" : "false");
		first = 0;
	}
	putchar(']');
}

static size_t stage_sampler_count(
	const te4_renderer_shader_normalized_program *program,
	te4_renderer_shader_stage stage)
{
	size_t count = 0;
	size_t index;

	for (index = 0;
		index < te4_renderer_shader_normalized_program_sampler_target_count(
			program); ++index) {
		const te4_renderer_shader_sampler_target_info *target =
			te4_renderer_shader_normalized_program_sampler_target_at(program,
				index);
		if (target && target->stage == stage) ++count;
	}
	return count;
}

static const char *builtin_kind_name(
	te4_renderer_shader_builtin_kind kind)
{
	switch (kind) {
	case TE4_RENDERER_SHADER_BUILTIN_MODEL_VIEW_PROJECTION:
		return "model-view-projection";
	case TE4_RENDERER_SHADER_BUILTIN_RENDER_TARGET_PIXEL_EXTENT:
		return "render-target-pixel-extent";
	default:
		return NULL;
	}
}

static int emit_compiler_input(
	const te4_renderer_shader_normalized_program *program,
	const te4_renderer_shader_manifest *manifest,
	const te4_renderer_shader_manifest_source_desc *input_sources,
	size_t input_source_count,
	const char *output_directory)
{
	te4_renderer_shader_normalized_stage_info stages[2];
	const char *stage_files[2] = { "normalized.vert", "normalized.frag" };
	char path[4096];
	int path_length;
	size_t index;

	if (!program || !manifest || !input_sources || input_source_count == 0 ||
		input_source_count > 2 || !output_directory || !output_directory[0])
		return 0;
	for (index = 0; index < 2; ++index) {
		te4_renderer_shader_stage stage = index == 0 ?
			TE4_RENDERER_SHADER_STAGE_VERTEX :
			TE4_RENDERER_SHADER_STAGE_FRAGMENT;
		if (!te4_renderer_shader_normalized_program_stage(program, stage,
			&stages[index]))
			return 0;
		path_length = snprintf(path, sizeof(path), "%s/%s", output_directory,
			stage_files[index]);
		if (path_length < 0 || (size_t)path_length >= sizeof(path) ||
			!write_bytes(path, stages[index].source, stages[index].source_size))
			return 0;
	}
	for (index = 0; index < input_source_count; ++index) {
		const te4_renderer_shader_manifest_source_desc *source =
			&input_sources[index];
		const char *suffix = source->stage == TE4_RENDERER_SHADER_STAGE_VERTEX ?
			"vert" : "frag";
		if (!source->source || source->source_size == 0 || !source->source_name ||
			!source->source_name[0])
			return 0;
		path_length = snprintf(path, sizeof(path), "%s/original.%s",
			output_directory, suffix);
		if (path_length < 0 || (size_t)path_length >= sizeof(path) ||
			!write_bytes(path, source->source, source->source_size))
			return 0;
	}

	fputs("{\"status\":\"normalized\",\"phase\":\"compiler-input\","
		"\"schema\":\"te4-normalized-shader-input-v2\","
		"\"profile\":\"legacy-glsl-v1\",", stdout);
	printf("\"manifest_version\":%u,\"manifest_abi_hash\":\"%016llx\","
		"\"preprocessor_hash\":\"%016llx\",\"normalizer_version\":%u,"
		"\"binding_layout_version\":%u,\"coordinate_semantics_version\":%u,"
		"\"normalized_artifact_hash\":\"%016llx\",",
		te4_renderer_shader_manifest_version(manifest),
		(unsigned long long)te4_renderer_shader_manifest_abi_hash(manifest),
		(unsigned long long)te4_renderer_shader_manifest_preprocessor_hash(
			manifest),
		te4_renderer_shader_normalized_program_version(program),
		te4_renderer_shader_normalized_program_binding_layout_version(program),
		te4_renderer_shader_normalized_program_coordinate_version(program),
		(unsigned long long)te4_renderer_shader_normalized_program_hash(program));
	fputs("\"original_sources\":[", stdout);
	for (index = 0; index < input_source_count; ++index) {
		const te4_renderer_shader_manifest_source_desc *source =
			&input_sources[index];
		if (index != 0) putchar(',');
		fputs("{\"stage\":", stdout);
		json_string(stage_name(source->stage));
		fputs(",\"source_name\":", stdout);
		json_string(source->source_name);
		fputs(",\"file\":", stdout);
		json_string(source->stage == TE4_RENDERER_SHADER_STAGE_VERTEX ?
			"original.vert" : "original.frag");
		putchar('}');
	}
	fputs("],\"sampler_targets\":[", stdout);
	for (index = 0;
		index < te4_renderer_shader_normalized_program_sampler_target_count(
			program); ++index) {
		const te4_renderer_shader_sampler_target_info *target =
			te4_renderer_shader_normalized_program_sampler_target_at(program,
				index);
		const char *type_name;
		if (!target || !(type_name = sampler_type_name(target->type))) return 0;
		if (index != 0) putchar(',');
		fputs("{\"name\":", stdout);
		json_string(target->name);
		fputs(",\"physical_name\":", stdout);
		json_string(target->physical_name);
		fputs(",\"type\":", stdout);
		json_string(type_name);
		fputs(",\"stage\":", stdout);
		json_string(stage_name(target->stage));
		printf(",\"is_array\":%s,\"element_index\":%u,\"array_length\":%u,"
			"\"resource_index\":%u,\"spirv_set\":%u,"
			"\"spirv_binding\":%u}", target->is_array ? "true" : "false",
			target->element_index,
			target->array_length, target->resource_index, target->spirv_set,
			target->spirv_binding);
	}
	fputs("],\"builtin_targets\":[", stdout);
	for (index = 0;
		index < te4_renderer_shader_normalized_program_builtin_target_count(
			program); ++index) {
		const te4_renderer_shader_builtin_target_info *target =
			te4_renderer_shader_normalized_program_builtin_target_at(program,
				index);
		const char *kind_name;
		const char *target_stage_name;
		if (!target || !(kind_name = builtin_kind_name(target->kind)) ||
			!(target_stage_name = stage_name(target->stage)))
			return 0;
		if (index != 0) putchar(',');
		fputs("{\"kind\":", stdout);
		json_string(kind_name);
		fputs(",\"stage\":", stdout);
		json_string(target_stage_name);
		printf(",\"uniform_slot\":%u,\"offset\":%u,\"size\":%u,"
			"\"base_alignment\":%u,\"matrix_stride\":%u}",
			target->uniform_slot, target->offset, target->size,
			target->base_alignment, target->matrix_stride);
	}
	fputs("],\"stages\":[", stdout);
	for (index = 0; index < 2; ++index) {
		te4_renderer_shader_stage stage = index == 0 ?
			TE4_RENDERER_SHADER_STAGE_VERTEX :
			TE4_RENDERER_SHADER_STAGE_FRAGMENT;
		if (index != 0) putchar(',');
		fputs("{\"stage\":", stdout);
		json_string(stage_name(stage));
		fputs(",\"entrypoint\":", stdout);
		json_string(stages[index].entrypoint);
		fputs(",\"source_name\":", stdout);
		json_string(stages[index].source_name);
		fputs(",\"source_file\":", stdout);
		json_string(stage_files[index]);
		printf(",\"synthesized\":%s,\"uniform_slot\":%u,"
			"\"uniform_block_size\":%u,\"resources\":{"
			"\"samplers\":%zu,\"storage_textures\":0,"
			"\"storage_buffers\":0,\"uniform_buffers\":%u},"
			"\"inputs\":",
			stages[index].synthesized ? "true" : "false",
			stages[index].uniform_slot, stages[index].uniform_block_size,
			stage_sampler_count(program, stage),
			stages[index].uniform_block_size != 0 ? 1u : 0u);
		print_expected_interfaces(program, stage,
			TE4_RENDERER_SHADER_INTERFACE_INPUT);
		fputs(",\"outputs\":", stdout);
		print_expected_interfaces(program, stage,
			TE4_RENDERER_SHADER_INTERFACE_OUTPUT);
		putchar('}');
	}
	fputs("]}\n", stdout);
	return 1;
}

int main(int argc, char **argv)
{
	te4_renderer_shader_manifest_source_desc source_descs[2];
	te4_renderer_shader_manifest_desc manifest_desc;
	te4_renderer_shader_manifest_diagnostic manifest_diagnostic;
	te4_renderer_shader_normalizer_diagnostic normalizer_diagnostic;
	te4_renderer_shader_manifest *manifest = NULL;
	te4_renderer_shader_normalized_program *program = NULL;
	te4_renderer_shader_normalized_stage_info vertex;
	te4_renderer_shader_normalized_stage_info fragment;
	te4_renderer_shader_stage stage = TE4_RENDERER_SHADER_STAGE_FRAGMENT;
	te4_renderer_status status;
	char *sources[2] = { NULL, NULL };
	size_t source_sizes[2] = { 0, 0 };
	size_t source_count = 1;
	size_t source_index;
	int compiler_input_mode = 0;
	const char *output_directory = NULL;

	if (argc == 6 && strcmp(argv[1], "compiler-input") == 0) {
		compiler_input_mode = 1;
		output_directory = argv[5];
	} else if (argc == 7 && strcmp(argv[1], "compiler-input-pair") == 0) {
		compiler_input_mode = 2;
		source_count = 2;
		output_directory = argv[6];
	} else if (argc != 3) {
		fprintf(stderr, "usage: shader-profile-probe <frag|vert> <path>\n"
			"       shader-profile-probe compiler-input <frag|vert> <path> "
			"<logical-source-name> <output-directory>\n"
			"       shader-profile-probe compiler-input-pair <vertex-path> "
			"<vertex-logical-name> <fragment-path> <fragment-logical-name> "
			"<output-directory>\n");
		return 2;
	}
	if (compiler_input_mode != 2 &&
		strcmp(argv[compiler_input_mode ? 2 : 1], "frag") != 0 &&
		strcmp(argv[compiler_input_mode ? 2 : 1], "vert") != 0) {
		fprintf(stderr, "shader stage must be frag or vert\n");
		return 2;
	}
	memset(source_descs, 0, sizeof(source_descs));
	memset(&manifest_desc, 0, sizeof(manifest_desc));
	if (compiler_input_mode == 2) {
		source_descs[0].stage = TE4_RENDERER_SHADER_STAGE_VERTEX;
		source_descs[0].source_name = argv[3];
		source_descs[1].stage = TE4_RENDERER_SHADER_STAGE_FRAGMENT;
		source_descs[1].source_name = argv[5];
		sources[0] = read_source(argv[2], &source_sizes[0]);
		sources[1] = read_source(argv[4], &source_sizes[1]);
		if (!sources[0] || !sources[1]) {
			fprintf(stderr, "cannot read paired shader sources\n");
			free(sources[0]);
			free(sources[1]);
			return 3;
		}
	} else {
		stage = strcmp(argv[compiler_input_mode ? 2 : 1], "vert") == 0 ?
			TE4_RENDERER_SHADER_STAGE_VERTEX :
			TE4_RENDERER_SHADER_STAGE_FRAGMENT;
		source_descs[0].stage = stage;
		source_descs[0].source_name = compiler_input_mode ? argv[4] : argv[2];
		sources[0] = read_source(argv[compiler_input_mode ? 3 : 2],
			&source_sizes[0]);
		if (!sources[0]) {
			fprintf(stderr, "cannot read shader source: %s\n",
				argv[compiler_input_mode ? 3 : 2]);
			return 3;
		}
	}
	for (source_index = 0; source_index < source_count; ++source_index) {
		source_descs[source_index].source = sources[source_index];
		source_descs[source_index].source_size = source_sizes[source_index];
	}
	manifest_desc.profile = TE4_RENDERER_SHADER_PROFILE_LEGACY_GLSL_V1;
	manifest_desc.sources = source_descs;
	manifest_desc.source_count = source_count;
	status = te4_renderer_shader_manifest_create(&manifest_desc, &manifest,
		&manifest_diagnostic);
	if (status != TE4_RENDERER_OK) {
		fputs("{\"status\":\"unsupported\",\"phase\":\"manifest\",\"code\":",
			stdout);
		json_string(manifest_code_name(manifest_diagnostic.code));
		printf(",\"line\":%u,\"column\":%u,\"message\":",
			manifest_diagnostic.location.line,
			manifest_diagnostic.location.column);
		json_string(manifest_diagnostic.message);
		fputs("}\n", stdout);
		free(sources[0]);
		free(sources[1]);
		return status == TE4_RENDERER_UNSUPPORTED ? 0 : 4;
	}
	status = te4_renderer_shader_normalize_program(manifest, &program,
		&normalizer_diagnostic);
	if (status != TE4_RENDERER_OK) {
		fputs("{\"status\":\"unsupported\",\"phase\":\"normalizer\",\"code\":",
			stdout);
		json_string(normalizer_code_name(normalizer_diagnostic.code));
		printf(",\"line\":%u,\"column\":%u,\"message\":",
			normalizer_diagnostic.location.line,
			normalizer_diagnostic.location.column);
		json_string(normalizer_diagnostic.message);
		fputs("}\n", stdout);
		te4_renderer_shader_manifest_destroy(manifest);
		free(sources[0]);
		free(sources[1]);
		return status == TE4_RENDERER_UNSUPPORTED ? 0 : 5;
	}
	(void)te4_renderer_shader_normalized_program_stage(program,
		TE4_RENDERER_SHADER_STAGE_VERTEX, &vertex);
	(void)te4_renderer_shader_normalized_program_stage(program,
		TE4_RENDERER_SHADER_STAGE_FRAGMENT, &fragment);
	if (compiler_input_mode) {
		if (!emit_compiler_input(program, manifest, source_descs, source_count,
			output_directory)) {
			fprintf(stderr, "cannot write compiler input bundle\n");
			te4_renderer_shader_normalized_program_destroy(program);
			te4_renderer_shader_manifest_destroy(manifest);
			free(sources[0]);
			free(sources[1]);
			return 6;
		}
		te4_renderer_shader_normalized_program_destroy(program);
		te4_renderer_shader_manifest_destroy(manifest);
		free(sources[0]);
		free(sources[1]);
		return 0;
	}
	printf("{\"status\":\"normalized\",\"phase\":\"normalizer\"," 
		"\"code\":\"ok\",\"artifact_hash\":\"%016llx\"," 
		"\"sampler_targets\":%zu,\"interface_targets\":%zu,"
		"\"builtin_targets\":%zu,\"vertex_source_map_entries\":%zu,"
		"\"fragment_source_map_entries\":%zu,\"vertex_bytes\":%zu,"
		"\"fragment_bytes\":%zu,\"synthesized_vertex\":%s,"
		"\"synthesized_fragment\":%s}\n",
		(unsigned long long)te4_renderer_shader_normalized_program_hash(program),
		te4_renderer_shader_normalized_program_sampler_target_count(program),
		te4_renderer_shader_normalized_program_interface_target_count(program),
		te4_renderer_shader_normalized_program_builtin_target_count(program),
		te4_renderer_shader_normalized_program_source_map_count(program,
			TE4_RENDERER_SHADER_STAGE_VERTEX),
		te4_renderer_shader_normalized_program_source_map_count(program,
			TE4_RENDERER_SHADER_STAGE_FRAGMENT),
		vertex.source_size, fragment.source_size,
		vertex.synthesized ? "true" : "false",
		fragment.synthesized ? "true" : "false");
	te4_renderer_shader_normalized_program_destroy(program);
	te4_renderer_shader_manifest_destroy(manifest);
	free(sources[0]);
	free(sources[1]);
	return 0;
}
