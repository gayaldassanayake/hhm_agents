const string READ_ONLY_ERROR = "Only read-only SELECT queries are allowed.";

final string:RegExp STRING_LITERAL = re `'([^']|'')*'`;
final string:RegExp LINE_COMMENT = re `--[^\n]*`;
final string:RegExp BLOCK_COMMENT = re `/\*[\s\S]*?\*/`;
final string:RegExp LEADING_READ_KEYWORD = re `^(select|with)($|[^A-Za-z0-9_])`;
final string:RegExp STATEMENT_BREAK = re `;\s*\S`;
final string:RegExp WRITE_KEYWORD = re `(^|[^A-Za-z0-9_])(insert|update|delete|merge|drop|alter|create|truncate|grant|revoke|copy|call|do)($|[^A-Za-z0-9_])`;

isolated function checkReadOnlyQuery(string query) returns error? {
    string cleaned = STRING_LITERAL.replaceAll(query, "''");
    cleaned = BLOCK_COMMENT.replaceAll(cleaned, " ");
    cleaned = LINE_COMMENT.replaceAll(cleaned, " ").trim().toLowerAscii();
    if LEADING_READ_KEYWORD.find(cleaned) is () || STATEMENT_BREAK.find(cleaned) !is ()
            || WRITE_KEYWORD.find(cleaned) !is () {
        return error(READ_ONLY_ERROR);
    }
}

isolated function trimResult(json result, int maxChars = 12000) returns string {
    string text = result.toString();
    if text.length() <= maxChars {
        return text;
    }
    return text.substring(0, maxChars) +
        string `${"\n"}[truncated: result was ${text.length()} characters; narrow the query]`;
}
