import ballerina/lang.regexp;
import ballerina/time;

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

isolated function stripKeys(json value, string[] keys) returns json {
    if value is json[] {
        return from json item in value
            select stripKeys(item, keys);
    }
    if value is map<json> {
        map<json> kept = {};
        foreach [string, json] [k, v] in value.entries() {
            if keys.indexOf(k) is () {
                kept[k] = stripKeys(v, keys);
            }
        }
        return kept;
    }
    return value;
}

final string:RegExp ODATA_DATE = re `/Date\((-?\d+)\)/`;

isolated function convertODataDates(json value) returns json {
    if value is json[] {
        return from json item in value
            select convertODataDates(item);
    }
    if value is map<json> {
        map<json> converted = {};
        foreach [string, json] [k, v] in value.entries() {
            converted[k] = convertODataDates(v);
        }
        return converted;
    }
    if value is string {
        regexp:Groups? g = ODATA_DATE.findGroups(value);
        if g is regexp:Groups && value == (<regexp:Span>g[0]).substring() {
            int|error ms = int:fromString((<regexp:Span>g[1]).substring());
            if ms is int {
                time:Civil civil = time:utcToCivil(<time:Utc>[ms / 1000, 0.0d]);
                return string `${civil.year}-${civil.month < 10 ? "0" : ""}${civil.month}-${civil.day < 10 ? "0" : ""}${civil.day}`;
            }
        }
    }
    return value;
}
