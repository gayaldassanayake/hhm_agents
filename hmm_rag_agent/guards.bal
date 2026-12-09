const string READ_ONLY_ERROR = "Only read-only SELECT queries are allowed.";

final string:RegExp COMMENT_OR_LITERAL = re `--[^\n]*|/\*[\s\S]*?\*/|'([^']|'')*'`;
final string:RegExp LEADING_READ_KEYWORD = re `^(select|with)($|[^A-Za-z0-9_])`;
final string:RegExp STATEMENT_BREAK = re `;\s*\S`;
final string:RegExp WRITE_KEYWORD = re `(^|[^A-Za-z0-9_])(insert|update|delete|merge|drop|alter|create|truncate|grant|revoke|copy|call|do)($|[^A-Za-z0-9_])`;

isolated function checkReadOnlyQuery(string query) returns error? {
    string cleaned = COMMENT_OR_LITERAL.replaceAll(query, " ").trim().toLowerAscii();
    if LEADING_READ_KEYWORD.find(cleaned) is () || STATEMENT_BREAK.find(cleaned) !is ()
            || WRITE_KEYWORD.find(cleaned) !is () {
        return error(READ_ONLY_ERROR);
    }
}

isolated function trimResult(json result, int maxChars = 12000) returns string {
    string text = result.toJsonString();
    if text.length() <= maxChars {
        return text;
    }
    return text.substring(0, maxChars) +
        string `${"\n"}[truncated: result was ${text.length()} characters; narrow the query]`;
}
