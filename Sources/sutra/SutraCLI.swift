import Foundation
import SutraCore

@main
struct SutraCLI {
    static func main() async {
        let logger = SutraLogger(category: .cli)
        let result = await SutraCommandRunner.run(arguments: CommandLine.arguments)

        if !result.stdout.isEmpty {
            FileHandle.standardOutput.write(Data(result.stdout.utf8))
        }
        if !result.stderr.isEmpty {
            FileHandle.standardError.write(Data(result.stderr.utf8))
            logger.warning("CLI exited with non-zero status code=\(result.exitCode.rawValue)")
        }

        Foundation.exit(result.exitCode.rawValue)
    }
}
