import ballerina/ai;
import ballerina/file;
import ballerina/io;
import ballerina/log;
import ballerinax/googleapis.drive;

const string DRIVE_FOLDER_MIME = "application/vnd.google-apps.folder";
const string PDF_MIME = "application/pdf";

final ai:VectorKnowledgeBase documentStore = new (check new ai:InMemoryVectorStore(), azureEmbeddingProvider, ai:DISABLE);

isolated function folderPath(string[] parents) returns string => string:'join("/", ...parents);

isolated function driveChildrenQuery(string folderId) returns string =>
    string `'${folderId}' in parents and trashed = false`;

isolated function formatMatches(ai:QueryMatch[] matches) returns string {
    if matches.length() == 0 {
        return "No matching documents found.";
    }
    string[] blocks = [];
    foreach [int, ai:QueryMatch] [i, m] in matches.enumerate() {
        ai:Metadata? metadata = m.chunk.metadata;
        string fileName = metadata?.fileName ?: "unknown";
        anydata folder = metadata is ai:Metadata ? metadata["folder"] : ();
        string location = folder is string && folder != "" ? folder + "/" + fileName : fileName;
        blocks.push(string `[${i + 1}] ${location}${"\n"}${m.chunk.content.toString()}`);
    }
    return string:'join("\n\n", ...blocks);
}

isolated function indexDriveDocuments() returns int|error {
    string[] missing = [];
    if googleDriveClientId == "" {
        missing.push("googleDriveClientId");
    }
    if googleDriveClientSecret == "" {
        missing.push("googleDriveClientSecret");
    }
    if googleDriveRefreshToken == "" {
        missing.push("googleDriveRefreshToken");
    }
    if driveFolderId == "" {
        missing.push("driveFolderId");
    }
    if missing.length() > 0 {
        return error("Drive is not configured, missing: " + string:'join(", ", ...missing));
    }
    drive:Client driveClient = check new ({
        auth: {
            clientId: googleDriveClientId,
            clientSecret: googleDriveClientSecret,
            refreshUrl: "https://oauth2.googleapis.com/token",
            refreshToken: googleDriveRefreshToken
        },
        retryConfig: {count: 3, interval: 2, backOffFactor: 2, statusCodes: [429, 500, 502, 503, 504]}
    });
    int[] counts = [0, 0];
    check indexFolder(driveClient, driveFolderId, [], counts);
    log:printInfo(string `Indexed ${counts[0]} documents as ${counts[1]} chunks`);
    return counts[1];
}

isolated function indexFolder(drive:Client driveClient, string folderId, string[] path, int[] counts) returns error? {
    stream<drive:File> files = check driveClient->getAllFiles(driveChildrenQuery(folderId));
    drive:File[] entries = from drive:File f in files
        select f;
    foreach drive:File entry in entries {
        string name = entry?.name ?: "";
        string? id = entry?.id;
        if id is () {
            continue;
        }
        if entry?.mimeType == DRIVE_FOLDER_MIME {
            check indexFolder(driveClient, id, [...path, name], counts);
            continue;
        }
        if entry?.mimeType != PDF_MIME {
            log:printWarn(string `Skipping ${name}: not a PDF`);
            continue;
        }
        int|error chunkCount = indexPdf(driveClient, id, name, folderPath(path));
        if chunkCount is error {
            log:printWarn(string `Skipping ${name}: ${chunkCount.message()}`);
            continue;
        }
        counts[0] += 1;
        counts[1] += chunkCount;
    }
}

isolated function indexPdf(drive:Client driveClient, string fileId, string fileName, string folder) returns int|error {
    drive:FileContent content = check driveClient->getFileContent(fileId);
    string tempPath = check file:createTemp(".pdf");
    int|error result = ingestPdf(tempPath, content.content, fileName, folder);
    error? removed = file:remove(tempPath);
    if removed is error {
        log:printWarn(string `Could not remove temp file for ${fileName}: ${removed.message()}`);
    }
    return result;
}

isolated function ingestPdf(string tempPath, byte[] bytes, string fileName, string folder) returns int|error {
    check io:fileWriteBytes(tempPath, bytes);
    ai:Document|ai:Document[] loaded = check (check new ai:TextDataLoader(tempPath)).load();
    ai:Document doc = loaded is ai:Document[] ? loaded[0] : loaded;
    doc.metadata = {fileName, "folder": folder};
    ai:Chunk[] chunks = check ai:chunkDocumentRecursively(doc, 800, 100);
    foreach ai:Chunk chunk in chunks {
        ai:Metadata base = chunk.metadata ?: {};
        base.fileName = fileName;
        base["folder"] = folder;
        chunk.metadata = base;
    }
    check documentStore.ingest(chunks);
    return chunks.length();
}

# Searches the HHM company documents (policies, meeting notes, client files) and returns the best matching passages.
#
# + query - what to look for, in natural language
# + return - up to 6 passages as `[n] <folder>/<fileName>` blocks, or a string starting with "Error:" when the search fails
@ai:AgentTool
isolated function searchDocuments(string query) returns string {
    do {
        return formatMatches(check documentStore.retrieve(query, 6));
    } on fail error e {
        return "Error: " + e.message();
    }
}
