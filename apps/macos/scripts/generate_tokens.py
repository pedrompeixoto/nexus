#!/usr/bin/env python3
"""Generate the macOS app's Swift design tokens from design/tokens/.

Reads the tokens through nexus.resolver.json (DTCG 2025.10 resolver module)
once per appearance, checks that both appearances agree on everything but
color, and writes Nexus/DesignSystem/Tokens.generated.swift.

Usage:
    generate_tokens.py           write the Swift file
    generate_tokens.py --check   exit 1 if the Swift file is out of date

Run it with `mise run tokens`. It needs only Python 3.9's standard library.
"""

import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
RESOLVER = ROOT / "design" / "tokens" / "nexus.resolver.json"
OUTPUT = ROOT / "apps" / "macos" / "Nexus" / "DesignSystem" / "Tokens.generated.swift"
APPEARANCES = ("light", "dark")
ALIAS = re.compile(r"^\{([^{}]+)\}$")


# --- Resolver ---------------------------------------------------------------


def load_json(path):
    with open(path, encoding="utf-8") as f:
        return json.load(f)


def deep_merge(into, source):
    for key, value in source.items():
        if isinstance(value, dict) and isinstance(into.get(key), dict):
            deep_merge(into[key], value)
        else:
            into[key] = value
    return into


def load_sources(sources, base_dir):
    tree = {}
    for source in sources:
        if "$ref" in source:
            deep_merge(tree, load_json(base_dir / source["$ref"]))
        else:
            deep_merge(tree, source)
    return tree


def resolve_tree(resolver_path, inputs):
    """Merge the token tree the resolver describes for the given inputs."""
    resolver = load_json(resolver_path)
    base_dir = resolver_path.parent
    tree = {}
    for step in resolver["resolutionOrder"]:
        ref = step["$ref"]
        if not ref.startswith("#/"):
            raise SystemExit("Unsupported resolutionOrder entry: " + ref)
        kind, name = ref[2:].split("/", 1)
        if kind == "sets":
            deep_merge(tree, load_sources(resolver["sets"][name]["sources"], base_dir))
        elif kind == "modifiers":
            modifier = resolver["modifiers"][name]
            context = inputs.get(name, modifier.get("default"))
            if context not in modifier["contexts"]:
                raise SystemExit("Unknown %s context: %s" % (name, context))
            deep_merge(tree, load_sources(modifier["contexts"][context], base_dir))
        else:
            raise SystemExit("Unsupported resolutionOrder entry: " + ref)
    return tree


def flatten(tree, path=(), inherited_type=None, out=None):
    """Map dotted token names to {"type", "value", "description"}."""
    if out is None:
        out = {}
    group_type = tree.get("$type", inherited_type)
    if "$value" in tree:
        out[".".join(path)] = {
            "type": group_type,
            "value": tree["$value"],
            "description": tree.get("$description", ""),
        }
        return out
    for key, child in tree.items():
        if not key.startswith("$") and isinstance(child, dict):
            flatten(child, path + (key,), group_type, out)
    return out


def resolve_aliases(tokens):
    def resolve(value, seen):
        if isinstance(value, str):
            match = ALIAS.match(value)
            if match:
                name = match.group(1)
                if name in seen:
                    raise SystemExit("Alias cycle at " + name)
                if name not in tokens:
                    raise SystemExit("Unknown alias " + value)
                return resolve(tokens[name]["value"], seen | {name})
            return value
        if isinstance(value, dict):
            return {k: resolve(v, seen) for k, v in value.items()}
        if isinstance(value, list):
            return [resolve(v, seen) for v in value]
        return value

    for name, token in tokens.items():
        token["value"] = resolve(token["value"], {name})
    return tokens


def resolve(appearance):
    tree = resolve_tree(RESOLVER, {"appearance": appearance})
    return tree, resolve_aliases(flatten(tree))


# --- Swift output -----------------------------------------------------------


def camel(name):
    parts = re.split(r"[-_]", name)
    word = parts[0] + "".join(p[:1].upper() + p[1:] for p in parts[1:])
    # "2xl" isn't a Swift identifier: spell the leading count out as x's.
    match = re.match(r"^(\d+)(x+)(.*)$", word)
    if match:
        word = "x" * int(match.group(1)) + match.group(2)[1:] + match.group(3)
    return word


def number(value):
    if isinstance(value, float) and value.is_integer():
        value = int(value)
    return repr(value)


def dimension(value):
    if not isinstance(value, dict) or value.get("unit") != "px":
        raise SystemExit("Expected a px dimension, got %r" % (value,))
    return number(value["value"])


def doc(description, indent="    "):
    return indent + "/// " + description if description else ""


FONT_WEIGHTS = {
    100: "ultraLight", 200: "thin", 300: "light", 400: "regular", 500: "medium",
    600: "semibold", 700: "bold", 800: "heavy", 900: "black",
}
FONT_DESIGNS = {"system-ui": ".default", "ui-monospace": ".monospaced"}
# The platform text style each Nexus style scales with.
SCALES_WITH = {
    "title": ".title2", "headline": ".headline", "body": ".body",
    "caption": ".caption", "code": ".body",
}


def text_style(name, token):
    value = token["value"]
    family = value["fontFamily"]
    family = family[0] if isinstance(family, list) else family
    if family not in FONT_DESIGNS:
        raise SystemExit("No Swift font design for family %r" % family)
    size = value["fontSize"]
    size_pt = float(dimension(size))
    line_height = round(size_pt * float(value["lineHeight"]))
    return (
        "    nonisolated static let {name} = TextStyle(\n"
        "        size: {size},\n"
        "        lineHeight: {line},\n"
        "        weight: .{weight},\n"
        "        design: {design},\n"
        "        scalesWith: {scales}\n"
        "    )"
    ).format(
        name=camel(name),
        size=dimension(size),
        line=line_height,
        weight=FONT_WEIGHTS[int(value["fontWeight"])],
        design=FONT_DESIGNS[family],
        scales=SCALES_WITH.get(name, ".body"),
    )


def rgb(token):
    value = token["value"]
    if value.get("colorSpace") != "srgb":
        raise SystemExit("Only sRGB colors are supported")
    r, g, b = value["components"]
    alpha = value.get("alpha", 1)
    return "(%s, %s, %s, %s)" % (number(r), number(g), number(b), number(alpha))


def group(tokens, prefix):
    names = [n for n in tokens if n.startswith(prefix + ".")]
    return [(n[len(prefix) + 1:], tokens[n]) for n in names]


def dimension_enum(type_name, description, tokens, prefix):
    lines = ["/// " + description, "nonisolated enum %s {" % type_name]
    for name, token in group(tokens, prefix):
        if doc(token["description"]):
            lines.append(doc(token["description"]))
        lines.append("    static let %s: CGFloat = %s" % (camel(name), dimension(token["value"])))
    lines.append("}")
    return "\n".join(lines)


def generate():
    trees, resolved = {}, {}
    for appearance in APPEARANCES:
        trees[appearance], resolved[appearance] = resolve(appearance)
    light, dark = resolved["light"], resolved["dark"]

    if set(light) != set(dark):
        raise SystemExit("Light and dark define different tokens: %s"
                         % sorted(set(light) ^ set(dark)))
    for name in light:
        if light[name]["type"] != "color" and light[name]["value"] != dark[name]["value"]:
            raise SystemExit("Non-color token %s differs between appearances" % name)

    version = trees["light"]["$extensions"]["nexus"]["version"]
    out = [
        "// Generated by apps/macos/scripts/generate_tokens.py from",
        "// design/tokens/nexus.resolver.json. Do not edit: change the tokens,",
        "// then run `mise run tokens`.",
        "//",
        "// Nexus design system %s" % version,
        "",
        "import AppKit",
        "import SwiftUI",
        "",
        "nonisolated enum DesignSystem {",
        '    static let version = "%s"' % version,
        "}",
        "",
        "// MARK: - Color",
        "",
        "/// Colors follow the system appearance on their own: each one is a",
        "/// dynamic color with a light and a dark value.",
        "extension Color {",
    ]
    for name, token in group(light, "color"):
        if doc(token["description"]):
            out.append(doc(token["description"]))
        out.append(
            '    nonisolated static let %s = Color(nsColor: .nexusDynamic("%s", light: %s, dark: %s))'
            % (camel(name), name, rgb(token), rgb(dark["color." + name]))
        )
    out += [
        "}",
        "",
        "extension NSColor {",
        "    nonisolated fileprivate static func nexusDynamic(",
        "        _ name: String,",
        "        light: (CGFloat, CGFloat, CGFloat, CGFloat),",
        "        dark: (CGFloat, CGFloat, CGFloat, CGFloat)",
        "    ) -> NSColor {",
        '        NSColor(name: "nexus." + name) { appearance in',
        "            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua",
        "            let c = isDark ? dark : light",
        "            return NSColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: c.3)",
        "        }",
        "    }",
        "}",
        "",
        "// MARK: - Typography",
        "",
        "extension TextStyle {",
    ]
    for name, token in group(light, "font.style"):
        if doc(token["description"]):
            out.append(doc(token["description"]))
        out.append(text_style(name, token))
    out += [
        "}",
        "",
        "// MARK: - Spacing, radius and size",
        "",
        dimension_enum("Spacing", "Spacing steps (`space.*`).", light, "space"),
        "",
        dimension_enum("Radius", "Corner radii (`radius.*`).", light, "radius"),
        "",
        dimension_enum("Size", "Component sizes (`size.*`).", light, "size"),
        "",
        "// MARK: - Opacity",
        "",
        "/// Opacities (`opacity.*`).",
        "nonisolated enum Opacity {",
    ]
    for name, token in group(light, "opacity"):
        if doc(token["description"]):
            out.append(doc(token["description"]))
        out.append("    static let %s: Double = %s" % (camel(name), number(token["value"])))
    out += ["}", ""]
    return "\n".join(out)


def main():
    swift = generate()
    if "--check" in sys.argv[1:]:
        current = OUTPUT.read_text(encoding="utf-8") if OUTPUT.exists() else ""
        if current != swift:
            print("%s is out of date. Run `mise run tokens`." % OUTPUT.relative_to(ROOT))
            return 1
        print("Swift tokens are up to date.")
        return 0
    OUTPUT.parent.mkdir(parents=True, exist_ok=True)
    OUTPUT.write_text(swift, encoding="utf-8")
    print("Wrote %s" % OUTPUT.relative_to(ROOT))
    return 0


if __name__ == "__main__":
    sys.exit(main())
