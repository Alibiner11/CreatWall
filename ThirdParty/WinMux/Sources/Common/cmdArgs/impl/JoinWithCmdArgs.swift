public struct JoinWithCmdArgs: CmdArgs {
    /*conforms*/ public var commonState: CmdArgsCommonState
    init(rawArgs: StrArrSlice) { self.commonState = .init(rawArgs) }
    public static let parser: CmdParser<Self> = .init(
        kind: .joinWith,
        allowInConfig: true,
        help: join_with_help_generated,
        flags: [
            "--window-id": optionalWindowIdFlag(),
        ],
        posArgs: [newMandatoryPosArgParser(\.direction, parseDirection, placeholder: "(left|down|up|right|auto)")],
    )

    public var direction: Lateinit<CardinalDirection?> = .uninitialized

    public init(rawArgs: [String], direction: CardinalDirection) {
        self.commonState = .init(rawArgs.slice)
        self.direction = .initialized(direction)
    }
}

private func parseDirection(i: PosArgParserInput) -> ParsedCliArgs<CardinalDirection?> {
    if i.arg == "auto" { return .init(.success(nil), advanceBy: 1) }
    return .init(parseEnum(i.arg, CardinalDirection.self).map(Optional.some), advanceBy: 1)
}
