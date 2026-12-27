import AppKit

/// Colors source code and Markdown in place, so character ranges still match the indexed text.
enum Highlighter {
  enum Token { case comment, string, number, keyword, type, heading, strong, code }

  struct Syntax {
    var lineComments = [String]()
    var blockComments = false
    var markup = false
    var ignoresCase = false
    var keywords = Set<String>()
  }

  private static let cLike = "break case catch class const continue default do else enum extends false final finally for if implements import interface new null private protected public return static struct super switch this throw throws true try void while"
  private static func words(_ list: String) -> Set<String> { Set(list.split(separator: " ").map(String.init)) }

  static func syntax(for ext: String) -> Syntax? {
    switch ext.lowercased() {
    case "swift":
      return Syntax(lineComments: ["//"], blockComments: true, keywords: words(cLike + " actor any as associatedtype async await defer deinit extension fileprivate func guard in init inout internal is lazy let mutating nil nonisolated open operator protocol repeat rethrows self Self some subscript throws typealias var weak where"))
    case "js", "jsx", "ts", "tsx":
      return Syntax(lineComments: ["//"], blockComments: true, keywords: words(cLike + " abstract as async await declare delete export from function in instanceof keyof let namespace of readonly type typeof undefined var yield"))
    case "java", "kt":
      return Syntax(lineComments: ["//"], blockComments: true, keywords: words(cLike + " abstract assert boolean byte char companion data double float fun in instanceof int is long object override package record sealed short synchronized val var volatile when"))
    case "c", "h", "cc", "cpp", "hpp":
      return Syntax(lineComments: ["//"], blockComments: true, keywords: words(cLike + " auto bool char constexpr delete double explicit extern float friend inline int long namespace nullptr operator override short signed sizeof template typedef typename union unsigned using virtual volatile"))
    case "go":
      return Syntax(lineComments: ["//"], blockComments: true, keywords: words("break case chan const continue default defer else fallthrough false for func go goto if import interface iota map nil package range return select struct switch true type var"))
    case "rs":
      return Syntax(lineComments: ["//"], blockComments: true, keywords: words("as async await break const continue crate dyn else enum extern false fn for if impl in let loop match mod move mut pub ref return self Self static struct super trait true type unsafe use where while"))
    case "py":
      return Syntax(lineComments: ["#"], keywords: words("False None True and as assert async await break class continue def del elif else except finally for from global if import in is lambda match nonlocal not or pass raise return self try while with yield"))
    case "rb":
      return Syntax(lineComments: ["#"], keywords: words("alias and begin break case class def do else elsif end ensure false for if in module next nil not or raise redo require rescue retry return self super then true unless until when while yield"))
    case "sh":
      return Syntax(lineComments: ["#"], keywords: words("case do done elif else esac exit export fi for function if in local readonly return set shift then trap unset until while"))
    case "sql":
      return Syntax(lineComments: ["--"], blockComments: true, ignoresCase: true, keywords: words("add all alter and as asc begin between by case cast column commit constraint count create cross current_date current_timestamp database default delete desc distinct drop else end exists false foreign from full group having if in index inner insert interval into is join key left like limit not null offset on or order outer over partition primary references replace returning right rollback select set sum table then true truncate union unique update using values view when where with"))
    case "yaml", "yml", "toml":
      return Syntax(lineComments: ["#"], keywords: words("true false null yes no on off"))
    case "json":
      return Syntax(keywords: words("true false null"))
    case "css":
      return Syntax(blockComments: true)
    case "html", "xml":
      return Syntax(markup: true)
    default:
      return nil
    }
  }

  /// Returns non-overlapping tokens in document order. Comments and strings win over what they contain.
  static func tokens(in text: String, ext: String) -> [(range: NSRange, token: Token)] {
    if ["md", "markdown"].contains(ext.lowercased()) { return scan(text, markdown) }
    guard let syntax = syntax(for: ext) else { return [] }
    var parts = [(String, Token)]()
    if syntax.markup {
      parts = [("<!--[\\s\\S]*?(?:-->|\\z)", .comment), ("\"[^\"\\n]*\"", .string), ("</?[A-Za-z][\\w:.-]*|/?>", .keyword)]
    } else {
      if syntax.blockComments { parts.append(("/\\*[\\s\\S]*?(?:\\*/|\\z)", .comment)) }
      for mark in syntax.lineComments {
        // A # or -- inside a word or URL fragment is not a comment.
        parts.append(((mark == "//" ? "(?<!:)" : "(?<![\\w$&{])") + mark + "[^\\n]*", .comment))
      }
      parts.append(("\"\"\"[\\s\\S]*?(?:\"\"\"|\\z)|\"(?:\\\\.|[^\"\\\\\\n])*\"|'(?:\\\\.|[^'\\\\\\n])*'|`(?:\\\\.|[^`\\\\])*`", .string))
      parts.append(("\\b(?:0x[0-9A-Fa-f_]+|\\d[\\d_]*(?:\\.\\d+)?(?:[eE][+-]?\\d+)?)\\b", .number))
      if !syntax.keywords.isEmpty {
        let list = syntax.keywords.sorted().joined(separator: "|")
        parts.append(((syntax.ignoresCase ? "(?i:\\b(?:\(list))\\b)" : "\\b(?:\(list))\\b"), .keyword))
      }
      if !syntax.ignoresCase { parts.append(("\\b[A-Z][A-Z0-9]*+[a-z][A-Za-z0-9]*+\\b", .type)) }
    }
    return scan(text, parts)
  }

  private static let markdown: [(String, Token)] = [
    ("^```[\\s\\S]*?(?:^```|\\z)", .code), ("`[^`\\n]+`", .code), ("^#{1,6} [^\\n]*", .heading),
    ("\\*\\*[^*\\n]+\\*\\*|__[^_\\n]+__", .strong), ("^> [^\\n]*", .comment),
    ("^[ \\t]*(?:[-*+]|\\d+\\.) ", .keyword), ("\\[[^\\[\\]\\r\\n]{1,300}\\]\\([^()\\s]{1,2000}\\)", .string),
  ]

  private static func scan(_ text: String, _ parts: [(String, Token)]) -> [(range: NSRange, token: Token)] {
    let pattern = parts.map { "(" + $0.0 + ")" }.joined(separator: "|")
    guard let regex = try? NSRegularExpression(pattern: pattern, options: .anchorsMatchLines) else { return [] }
    return regex.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length)).compactMap { match in
      guard let i = parts.indices.first(where: { match.range(at: $0 + 1).location != NSNotFound }) else { return nil }
      return (match.range, parts[i].1)
    }
  }

  static func attributes(for token: Token, size: CGFloat) -> [NSAttributedString.Key: Any] {
    switch token {
    case .comment: return [.foregroundColor: NSColor.secondaryLabelColor]
    case .string: return [.foregroundColor: NSColor.systemRed]
    case .number: return [.foregroundColor: NSColor.systemBlue]
    case .keyword: return [.foregroundColor: NSColor.systemPink]
    case .type: return [.foregroundColor: NSColor.systemTeal]
    case .heading: return [.font: NSFont.systemFont(ofSize: size + 4, weight: .bold)]
    case .strong: return [.font: NSFont.systemFont(ofSize: size, weight: .semibold)]
    case .code: return [.font: NSFont.monospacedSystemFont(ofSize: size - 1, weight: .regular), .foregroundColor: NSColor.systemPurple]
    }
  }
}
