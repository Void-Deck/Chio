import Chio
import SwiftTUI

@MainActor
extension PerfCatalog {
    mutating func addForms() {
        #if CHIO_PERF_MISSING_FormField
        skip("FormField", scenarioIDs: ["form-field"])
        #else
        scenarios.append(PerfScenario("form-field", covers: ["FormField", "ChioTextFieldStyle"],
                                      keys: [KeyPress(.character("z"))], interaction: "Type z", expected: "Characters 1") {
            FormScene(control: .field).style(.default)
        })
        #endif
        for control in FormControl.allCases where control != .field {
            scenarios.append(PerfScenario("form-\(control.rawValue)", covers: control.styles,
                                          keys: control.keys, interaction: control.gesture,
                                          expected: control.expected) {
                FormScene(control: control).style(.default)
            })
        }
    }
}

private enum FormControl: String, CaseIterable {
    case field, secure, editor, toggle, picker, slider, stepper

    var styles: [String] {
        switch self {
        case .field: ["FormField", "ChioTextFieldStyle"]
        case .secure: ["ChioTextFieldStyle"]
        case .editor: ["ChioTextEditorStyle"]
        case .toggle: ["ChioToggleStyle"]
        case .picker: ["ChioPickerStyle"]
        case .slider: ["ChioSliderStyle"]
        case .stepper: ["ChioStepperStyle"]
        }
    }

    var keys: [KeyPress] {
        switch self {
        case .field, .secure, .editor: [KeyPress(.character("z"))]
        case .toggle: [KeyPress(.return)]
        case .picker: [KeyPress(.arrowDown)]
        case .slider, .stepper: [KeyPress(.arrowRight)]
        }
    }

    var gesture: String {
        switch self {
        case .field, .secure, .editor: "Type z"
        case .toggle: "Return"
        case .picker: "Down"
        case .slider, .stepper: "Right"
        }
    }

    var expected: String {
        switch self {
        case .field, .secure, .editor: "Characters 1"
        case .toggle: "Is on true"
        case .picker: "Choice 1"
        case .slider: "Position 1"
        case .stepper: "Quantity 1"
        }
    }
}

private struct FormScene: View {
    let control: FormControl
    @State private var text = ""
    @State private var isOn = false
    @State private var choice = 0
    @State private var position = 0.0
    @State private var quantity = 0

    var body: some View {
        VStack(alignment: .leading) {
            switch control {
            case .field:
                #if !CHIO_PERF_MISSING_FormField
                FormField("Name", description: "Required", error: "Add a name") {
                    TextField("Name", text: $text)
                }
                #endif
                Text("Characters \(text.count)")
            case .secure:
                SecureField("Password", text: $text)
                Text("Characters \(text.count)")
            case .editor:
                TextEditor(text: $text).frame(height: 8)
                Text("Characters \(text.count)")
            case .toggle:
                Toggle("Mode", isOn: $isOn)
                Text("Is on \(isOn)")
            case .picker:
                Picker("Mode", selection: $choice) {
                    Text("First").tag(0)
                    Text("Second").tag(1)
                }
                Text("Choice \(choice)")
            case .slider:
                Slider("Position", value: $position, in: 0...5, step: 1)
                Text("Position \(Int(position))")
            case .stepper:
                Stepper("Quantity", value: $quantity, in: 0...5)
                Text("Quantity \(quantity)")
            }
        }
        .frame(width: 52)
    }
}
