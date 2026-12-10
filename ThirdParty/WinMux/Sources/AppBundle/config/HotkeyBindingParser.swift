import AppKit
import Common
import HotKey
import TOMLKit

func parseBindings(
    _ raw: TOMLValueConvertible,
    _ backtrace: TomlBacktrace,
    _ errors: inout [TomlParseError],
    _ mapping: [String: Key],
    retireDirectionalWindowShortcuts: Bool,
    retireWorkspaceShortcuts: Bool = false,
) -> (chordBindings: [String: HotkeyBinding], sequenceBindings: [String: SequenceBinding]) {
    guard let rawTable = raw.table else {
        errors += [expectedActualTypeError(expected: .table, actual: raw.type, backtrace)]
        return ([:], [:])
    }
    var chordResult: [String: HotkeyBinding] = [:]
    var seqResult: [String: SequenceBinding] = [:]
    for (binding, rawCommand): (String, TOMLValueConvertible) in rawTable {
        if retireWorkspaceShortcuts, containsWorkspaceShortcut(rawCommand) { continue }
        let backtrace = backtrace + .key(binding)
        if parseSequenceBindingIfPresent(binding, rawCommand, backtrace, mapping, errors: &errors, result: &seqResult) {
            continue
        }
        parseChordBinding(binding, rawCommand, backtrace, mapping, errors: &errors, result: &chordResult,
                          retireDirectionalWindowShortcuts: retireDirectionalWindowShortcuts)
    }
    return (chordResult, seqResult)
}

func parseBinding(_ raw: String, _ backtrace: TomlBacktrace, _ mapping: [String: Key]) -> ParsedToml<(NSEvent.ModifierFlags, Key)> {
    let rawKeys = raw.split(separator: "-")
    let modifiers: ParsedToml<NSEvent.ModifierFlags> = rawKeys.dropLast()
        .mapAllOrFailure {
            modifiersMap[String($0)].orFailure(.semantic(backtrace, "Can't parse modifiers in '\(raw)' binding"))
        }
        .map { NSEvent.ModifierFlags($0) }
    let key: ParsedToml<Key> = rawKeys.last.flatMap { mapping[String($0)] }
        .orFailure(.semantic(backtrace, "Can't parse the key in '\(raw)' binding"))
    return modifiers.flatMap { modifiers -> ParsedToml<(NSEvent.ModifierFlags, Key)> in
        key.flatMap { key -> ParsedToml<(NSEvent.ModifierFlags, Key)> in
            .success((modifiers, key))
        }
    }
}

private func parseSequenceBindingIfPresent(
    _ binding: String,
    _ rawCommand: TOMLValueConvertible,
    _ backtrace: TomlBacktrace,
    _ mapping: [String: Key],
    errors: inout [TomlParseError],
    result: inout [String: SequenceBinding]
) -> Bool {
    guard looksLikeSequenceBinding(binding, mapping) else { return false }
    let parsedPrefix = tryParseSequenceBinding(binding, backtrace, mapping)
    guard parsedPrefix.isSuccess else { return false }
    let seqBindingResult: ParsedToml<SequenceBinding> = parsedPrefix.flatMap { prefix, key in
        parseCommandOrCommands(rawCommand).toParsedToml(backtrace).map { cmds in
            SequenceBinding(prefix: prefix, key: key, commands: cmds, descriptionWithKeyNotation: binding)
        }
    }
    guard let seqBinding = seqBindingResult.getOrNil(appendErrorTo: &errors) else { return true }
    if result.keys.contains(seqBinding.descriptionWithKeyNotation) {
        errors.append(.semantic(backtrace, "'\(seqBinding.descriptionWithKeyNotation)' Sequence binding redeclaration"))
    }
    result[seqBinding.descriptionWithKeyNotation] = seqBinding
    return true
}

private func parseChordBinding(
    _ binding: String,
    _ rawCommand: TOMLValueConvertible,
    _ backtrace: TomlBacktrace,
    _ mapping: [String: Key],
    errors: inout [TomlParseError],
    result: inout [String: HotkeyBinding],
    retireDirectionalWindowShortcuts: Bool,
) {
    let parsed: ParsedToml<HotkeyBinding> = parseBinding(binding, backtrace, mapping).flatMap { modifiers, key in
        parseCommandOrCommands(rawCommand).toParsedToml(backtrace).map {
            HotkeyBinding(modifiers, key, $0, descriptionWithKeyNotation: binding)
        }
    }
    if let chord = parsed.getOrNil(appendErrorTo: &errors) {
        // Skip retired commands before duplicate checking so another spelling of the same
        // chord can be recorded without rewriting the user's legacy source.
        if retireDirectionalWindowShortcuts,
           retiredDirectionalWindowCommands.contains(chord.commands.prettyDescription) { return }
        if result.keys.contains(chord.descriptionWithKeyCode) {
            errors.append(.semantic(backtrace, "'\(chord.descriptionWithKeyCode)' Binding redeclaration"))
        }
        result[chord.descriptionWithKeyCode] = chord
    }
}

private func looksLikeSequenceBinding(_ raw: String, _ mapping: [String: Key]) -> Bool {
    let rawKeys = raw.split(separator: "-")
    guard rawKeys.count == 2 else { return false }
    let first = String(rawKeys[0])
    guard modifiersMap[first] == nil else { return false }
    return mapping[first] != nil
}

private let retiredDirectionalWindowCommands = Set(["focus", "move", "join-with", "swap"].flatMap { command in
    CardinalDirection.allCases.map { "\(command) \($0.rawValue)" }
})

// Apply to chords, sequences and modifier taps before registration/conflict checking.
// Mouse and CLI workspace commands continue to use the normal command parser.
func containsWorkspaceShortcut(_ raw: TOMLValueConvertible) -> Bool {
    guard case .success(let commands) = parseCommandOrCommands(raw) else { return false }
    return commands.contains {
        $0 is WorkspaceCommand || $0 is WorkspaceBackAndForthCommand ||
            $0 is MoveNodeToWorkspaceCommand || $0 is MoveWorkspaceToMonitorCommand ||
            $0 is SummonWorkspaceCommand
    }
}
