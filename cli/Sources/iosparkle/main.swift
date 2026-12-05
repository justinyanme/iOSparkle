import Darwin
import IOSparkleCLICore

exit(await Command.run(arguments: Array(CommandLine.arguments.dropFirst())))
