import Foundation
import LoomCompiler
import LoomGlass

/// The Code tab and the standalone demo windows use the very same screen files.
public enum GalleryExamples {
    public static var directory: URL {
        LiquidGlassHostProfile.resourceDirectory().appendingPathComponent("Examples", isDirectory: true)
    }

    static let sources: [String: String] = {
        var result: [String: String] = [:]
        for (slug, _) in LiquidGlassRuntimeController.allComponentSlugs {
            let url = directory.appendingPathComponent(slug + ".loom")
            result[slug] = try? String(contentsOf: url, encoding: .utf8)
        }
        return result
    }()

    public static func document(_ slug: String) throws -> GlassDocument {
        guard let source = sources[slug], !source.isEmpty else {
            throw CocoaError(.fileReadNoSuchFile, userInfo: [NSFilePathErrorKey: slug + ".loom"])
        }
        return try GlassDocument(source: source)
    }
}

extension GalleryExamples {
    // Use the same syntax metadata as Loom's editor. Declarations, required
    // arguments and defaults cannot drift from the bundled public module.
    static let properties: [String: GlassValue] = {
        let source = GlassLibrary.makeLibraries().modules["glass:ui"] ?? ""
        let entries = LoomCompletion.browserSections(source: source, data: LoomCompletionData()).flatMap(\.items)
        var result: [String: GlassValue] = [:]
        for component in entries where component.kind == .component && component.name.hasPrefix("Glass") {
            guard component.parameters.first?.name == "id" else { continue }
            result[component.name] = .list(component.parameters.map { param in
                let (type, description) = property(param.name, of: component.name)
                let fallback = param.defaultValue ?? (param.optional ? "Optional" : "Required")
                return ["name":.string(param.name),"type":.string(type),"def":.string(fallback),
                        "desc":.string(description)]
            })
        }
        return result
    }()

    private static func property(_ name: String, of component: String) -> (String,String) {
        switch name {
        case "id": return ("string","Stable, unique identifier in this screen.")
        case "label": return ("string","Visible caption or accessible name.")
        case "symbol": return ("string","SF Symbol name.")
        case "symbols": return ("string[]","SF Symbols in the same order as the items.")
        case "iconPosition": return ("start / end","Place the symbol before or after the label.")
        case "size": return ("sm / md / lg / xl","Heights of 32, 40, 48 and 64 points.")
        case "color": return ("color","Fill or accent color.")
        case "ink": return ("color","Text and symbol color.")
        case "background": return ("color","Surface behind the glass.")
        case "tint": return ("number","Color coverage between 0 and 1.")
        case "width": return ("number","Width in points. Zero uses the measured label.")
        case "height": return ("number",component == "GlassAccordion" ? "Height of the expanded content." : "Height in points.")
        case "radius": return ("number","Corner radius in points.")
        case "disabled": return ("bool","Prevent input and dim the control.")
        case "interactive": return ("bool","Capture the whole card as a press target.")
        case "moving": return ("bool","Move the repeating label.")
        case "phase": return ("string","Set idle, pending or success from your task.")
        case "pending", "success": return ("string","Caption during the \(name) state.")
        case "items": return ("list","Supply items in display order.")
        case "selection": return ("$int / int","Zero-based index. Handle newValue in .onChange.")
        case "isOn","confirmed","checked","expanded","presented":
            return ("$bool / bool","Bind a flag or handle newValue in .onChange.")
        case "minimum","maximum","step": return ("number","Slider \(name) in value units.")
        case "value": return ("$number / number","Bind the current slider level.")
        case "destructive": return component == "GlassDialog" ? ("bool","Mark confirmation as destructive.") :
            ("int","Index of a destructive action. Use −1 for none.")
        case "description": return ("string","Secondary line under the label.")
        case "circle": return ("bool","Use a round check mark background.")
        case "panelWidth","panelHeight": return ("number","Size of the expanded panel in points.")
        case "placement": return ("auto / top / bottom","Choose where to open the panel.")
        case "text": return ("$string / string","Native editor content. Return emits glassSubmitted.")
        case "clearable": return ("bool","Show a clear button when there is text.")
        case "placeholder": return ("string","Hint shown for an empty value.")
        case "dismissOnBackdrop": return ("bool","Allow cancellation outside the panel.")
        case "messageLines": return ("int","Number of lines reserved for the message.")
        case "action": return ("string","Optional toast action. Emits glassToastAction.")
        case "duration": return ("number","Seconds before dismissal. Zero keeps it visible.")
        case "minYear","maxYear": return ("int","Inclusive year bound.")
        case "date": return ("$list / list","Year, month, day and optionally hour and minute.")
        case "showsTime": return ("bool","Add hour and minute wheels.")
        case "vertical": return ("bool","Move along the vertical axis.")
        case "trigger": return ("value","Change this value to start another wave.")
        case "anchor": return ("string","Id of the control that stays in place.")
        case "direction": return ("string","Use center, top, bottom, left or right.")
        case "colors": return ("color[4]","Four wave colors, from wake to leading edge.")
        default: return ("string","Displayed \(name).")
        }
    }
}
