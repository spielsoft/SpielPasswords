import Darwin
import Foundation
import SpielPasswordsCore
import CSVImportKit

// Local-only tool. Prints counts, header names, and account names, never field values.

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

/// Reads a line from the terminal with echo off.
func readSecret(_ prompt: String) -> String? {
    FileHandle.standardError.write(Data(prompt.utf8))
    var old = termios()
    guard tcgetattr(STDIN_FILENO, &old) == 0 else { return nil }
    var quiet = old
    quiet.c_lflag &= ~tcflag_t(ECHO)
    tcsetattr(STDIN_FILENO, TCSAFLUSH, &quiet)
    defer {
        tcsetattr(STDIN_FILENO, TCSAFLUSH, &old)
        FileHandle.standardError.write(Data("\n".utf8))
    }
    return readLine(strippingNewline: true)
}

func loadCSV(_ path: String) -> String {
    guard let data = FileManager.default.contents(atPath: path) else { fail("Cannot read \(path)") }
    do { return try CSVTextDecoding.decode(data) } catch { fail("\(path): \(error)") }
}

let args = Array(CommandLine.arguments.dropFirst())
guard let command = args.first else {
    fail("""
        usage: csv-import inspect <csv>
               csv-import convert <csv> <out.spielpasswords> [--ignore-column "Name"]...
        """)
}

switch command {
case "inspect":
    guard args.count == 2 else { fail("usage: csv-import inspect <csv>") }
    let table: CSVTable
    do { table = try CSVTable.parse(loadCSV(args[1])) } catch { fail("CSV error: \(error)") }
    let mapping = ColumnMapping(headers: table.headers)
    print("Rows (excluding blank rows): \(table.rows.count)")
    print("Stray byte order marks dropped at row starts: \(table.droppedRowStartBOMs)")
    print("Columns:")
    for (i, h) in table.headers.enumerated() {
        print("  \"\(h)\": \(mapping.field(at: i).map { "mapped to \($0)" } ?? "UNMAPPED")")
    }
    let badRows = table.mismatchedRowNumbers
    print("Rows with a different number of fields than the header (\(table.headers.count)) (\(badRows.count)): \(badRows.map(String.init).joined(separator: ", "))")
    print("Non-ASCII characters per column (counts only):")
    let profile = NonASCIIProfile.make(table)
    if profile.isEmpty { print("  none") }
    for p in profile {
        print("  \"\(p.header)\":")
        for c in p.counts { print("    \(c.codePoint) \(c.name): \(c.count)") }
    }

case "convert":
    var positional: [String] = []
    var ignored: [String] = []
    var i = 1
    while i < args.count {
        if args[i] == "--ignore-column" {
            guard i + 1 < args.count else { fail("--ignore-column needs a column name") }
            ignored.append(args[i + 1]); i += 2
        } else { positional.append(args[i]); i += 1 }
    }
    guard positional.count == 2 else {
        fail("usage: csv-import convert <csv> <out.spielpasswords> [--ignore-column \"Name\"]...")
    }
    let out = positional[1]
    if FileManager.default.fileExists(atPath: out) { fail("Refusing to overwrite \(out)") }

    let plan: ImportPlan
    let csvText = loadCSV(positional[0])
    do { plan = try CSVImport.plan(csv: csvText, ignoredColumns: ignored, now: Date()) }
    catch ImportError.unmappedColumns(let names) {
        fail("Unmapped columns: \(names.map { "\"\($0)\"" }.joined(separator: ", ")). Pass --ignore-column \"Name\" for each to drop it.")
    } catch ImportError.rowWidthMismatch(let rows, let expected) {
        fail("Rows \(rows.map(String.init).joined(separator: ", ")) have a different number of fields than the header (\(expected)). A field probably contains an unquoted comma or line break.")
    } catch { fail("Cannot plan the import: \(error)") }

    guard let password = readSecret("New master password: "), !password.isEmpty else { fail("No password entered.") }
    guard let again = readSecret("Confirm password: ") else { fail("No confirmation entered.") }
    if let problem = NewMasterPassword.validate(password, confirmation: again) { fail("Password rejected: \(problem)") }

    let data: Data
    do {
        data = try CSVImport.write(plan, password: password)
        try data.write(to: URL(fileURLWithPath: out), options: [.withoutOverwriting])
    } catch { fail("Write failed: \(error)") }

    let r = plan.report
    print("Records written: \(plan.records.count)")
    if r.droppedRowStartBOMs > 0 { print("Stray byte order marks dropped at row starts: \(r.droppedRowStartBOMs)") }
    print("Total logins: \(r.totalLogins)")
    print("Records with more than one login: \(r.multiLoginRecords)")
    print("User name / password line counts differed (\(r.mismatchedAccountNames.count)):")
    for n in r.mismatchedAccountNames { print("  \(n)") }
    print("Fields with blank lines between entries (\(r.interiorBlankLineAccountNames.count)):")
    for n in r.interiorBlankLineAccountNames { print("  \(n)") }
    print("Rows with an empty account name (\(r.emptyNameRows.count)): \(r.emptyNameRows.map(String.init).joined(separator: ", "))")
    print("Duplicate account names (\(r.duplicateNames.count)):")
    for d in r.duplicateNames { print("  \(d.name) x\(d.count)") }
    if r.unparsedDateCount > 0 { print("Dates that could not be parsed (run time used): \(r.unparsedDateCount)") }

    do {
        let v = try CSVImport.verify(fileData: data, password: password, plan: plan)
        print("Verification: \(v.ok ? "OK" : "FAIL") (\(v.records) records, \(v.logins) logins in file; CSV gave \(plan.records.count) and \(r.totalLogins))")
        if !v.ok { exit(2) }
    } catch { print("Verification: FAIL (\(error))"); exit(2) }

default:
    fail("Unknown command \(command)")
}
