import ballerina/ai;
import ballerina/file;
import ballerina/http;
import ballerina/io;
import ballerina/log;
import ballerina/sql;
import ballerinax/googleapis.drive;

const string DRIVE_FOLDER_MIME = "application/vnd.google-apps.folder";
const string PDF_MIME = "application/pdf";

const int INDEX_CONCURRENCY = 4;

type DriveFile record {|
    string id;
    string name;
    string folder;
    string modifiedTime;
|} & readonly;

type IndexedFile record {|
    string fileId;
    string fileName;
    string folder;
    string modifiedTime;
    int chunkCount;
|};

type SyncPlan record {|
    DriveFile[] toAdd;
    DriveFile[] toUpdate;
    IndexedFile[] toRemove;
    int unchanged;
|};

type DriveEntry record {
    string id;
    string name;
    string mimeType;
    string modifiedTime = "";
};

type DriveListing record {
    DriveEntry[] files;
    string nextPageToken?;
};

final ai:VectorKnowledgeBase documentStore = new (vectorStore, azureEmbeddingProvider, ai:DISABLE);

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

isolated function planSync(DriveFile[] drive, IndexedFile[] indexed) returns SyncPlan {
    map<IndexedFile> known = {};
    foreach IndexedFile file in indexed {
        known[file.fileId] = file;
    }
    map<boolean> present = {};
    SyncPlan plan = {toAdd: [], toUpdate: [], toRemove: [], unchanged: 0};
    foreach DriveFile file in drive {
        present[file.id] = true;
        IndexedFile? previous = known[file.id];
        if previous is () {
            plan.toAdd.push(file);
        } else if previous.modifiedTime != file.modifiedTime || previous.fileName != file.name
                || previous.folder != file.folder {
            plan.toUpdate.push(file);
        } else {
            plan.unchanged += 1;
        }
    }
    foreach IndexedFile file in indexed {
        if !present.hasKey(file.fileId) {
            plan.toRemove.push(file);
        }
    }
    return plan;
}

isolated function listDriveFiles() returns DriveFile[]|error {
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
    http:Client driveApi = check new ("https://www.googleapis.com/drive/v3", auth = {
        clientId: googleDriveClientId,
        clientSecret: googleDriveClientSecret,
        refreshUrl: "https://oauth2.googleapis.com/token",
        refreshToken: googleDriveRefreshToken
    }, retryConfig = {count: 3, interval: 2, backOffFactor: 2, statusCodes: [429, 500, 502, 503, 504]});
    DriveFile[] files = [];
    check listFolder(driveApi, driveFolderId, [], files);
    return files;
}

isolated function listPage(http:Client driveApi, string folderId, string? pageToken) returns DriveListing|error {
    string fields = "nextPageToken,files(id,name,mimeType,modifiedTime)";
    if pageToken is () {
        return driveApi->/files(q = driveChildrenQuery(folderId), fields = fields, pageSize = 1000,
                supportsAllDrives = true, includeItemsFromAllDrives = true);
    }
    return driveApi->/files(q = driveChildrenQuery(folderId), fields = fields, pageSize = 1000,
            supportsAllDrives = true, includeItemsFromAllDrives = true, pageToken = pageToken);
}

isolated function listFolder(http:Client driveApi, string folderId, string[] path, DriveFile[] files) returns error? {
    string? pageToken = ();
    while true {
        DriveListing page = check listPage(driveApi, folderId, pageToken);
        foreach DriveEntry entry in page.files {
            if entry.mimeType == DRIVE_FOLDER_MIME {
                check listFolder(driveApi, entry.id, [...path, entry.name], files);
            } else if entry.mimeType == PDF_MIME {
                files.push({id: entry.id, name: entry.name, folder: folderPath(path), modifiedTime: entry.modifiedTime});
            } else {
                log:printWarn(string `Skipping ${entry.name}: not a PDF`);
            }
        }
        pageToken = page.nextPageToken;
        if pageToken is () {
            return;
        }
    }
}

isolated function indexDriveDocuments() returns int|error {
    _ = check vectorDb->execute(`CREATE TABLE IF NOT EXISTS rag.indexed_files (
        file_id text PRIMARY KEY,
        file_name text NOT NULL,
        folder text NOT NULL,
        modified_time text NOT NULL,
        chunk_count integer NOT NULL,
        indexed_at timestamptz NOT NULL DEFAULT now())`);
    IndexedFile[] indexed = check loadIndexedFiles();
    DriveFile[]|error listed = listDriveFiles();
    if listed is error {
        if indexed.length() == 0 {
            return listed;
        }
        int total = totalChunks(indexed);
        log:printWarn(string `Could not list Drive, serving the existing index of ${indexed.length()} documents (${total} chunks): ${listed.message()}`);
        return total;
    }
    SyncPlan plan = planSync(listed, indexed);
    int failed = 0;
    foreach IndexedFile file in plan.toRemove {
        error? removed = removeDocument(file.fileId);
        if removed is error {
            failed += 1;
            log:printWarn(string `Could not remove ${file.fileName}: ${removed.message()}`);
        }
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
    DriveFile[] work = [...plan.toAdd, ...plan.toUpdate];
    int added = 0;
    int updated = 0;
    int offset = 0;
    while offset < work.length() {
        DriveFile[] batch = work.slice(offset, int:min(offset + INDEX_CONCURRENCY, work.length()));
        future<int|error>[] running = from DriveFile file in batch
            select start syncDocument(driveClient, file);
        foreach [int, future<int|error>] [i, run] in running.enumerate() {
            int|error chunkCount = wait run;
            DriveFile file = batch[i];
            if chunkCount is error {
                failed += 1;
                log:printWarn(string `Skipping ${file.name}: ${chunkCount.message()}`);
            } else if offset + i < plan.toAdd.length() {
                added += 1;
            } else {
                updated += 1;
            }
        }
        offset += batch.length();
    }
    int total = check storedChunks();
    log:printInfo(string `Synced documents: ${added} added, ${updated} updated, ${plan.toRemove.length() - failed} removed, ${plan.unchanged} unchanged, ${failed} failed (${total} chunks total)`);
    return total;
}

isolated function syncDocument(drive:Client driveClient, DriveFile file) returns int|error {
    check purgeChunks(file.id);
    int|error chunkCount = indexPdf(driveClient, file);
    if chunkCount is error {
        error? cleared = removeIndexedRow(file.id);
        if cleared is error {
            log:printWarn(string `Could not clear the index record of ${file.name}: ${cleared.message()}`);
        }
        return chunkCount;
    }
    _ = check vectorDb->execute(`INSERT INTO rag.indexed_files (file_id, file_name, folder, modified_time, chunk_count)
        VALUES (${file.id}, ${file.name}, ${file.folder}, ${file.modifiedTime}, ${chunkCount})
        ON CONFLICT (file_id) DO UPDATE SET file_name = EXCLUDED.file_name, folder = EXCLUDED.folder,
            modified_time = EXCLUDED.modified_time, chunk_count = EXCLUDED.chunk_count, indexed_at = now()`);
    return chunkCount;
}

isolated function purgeChunks(string fileId) returns error? {
    check documentStore.deleteByFilter({filters: [{key: "fileId", operator: ai:EQUAL, value: fileId}]});
}

isolated function removeIndexedRow(string fileId) returns error? {
    _ = check vectorDb->execute(`DELETE FROM rag.indexed_files WHERE file_id = ${fileId}`);
}

isolated function removeDocument(string fileId) returns error? {
    check purgeChunks(fileId);
    check removeIndexedRow(fileId);
}

isolated function loadIndexedFiles() returns IndexedFile[]|error {
    stream<IndexedFile, sql:Error?> rows = vectorDb->query(`SELECT file_id AS "fileId", file_name AS "fileName",
        folder, modified_time AS "modifiedTime", chunk_count AS "chunkCount" FROM rag.indexed_files`);
    return from IndexedFile row in rows
        select row;
}

isolated function storedChunks() returns int|error {
    return vectorDb->queryRow(`SELECT COALESCE(SUM(chunk_count), 0)::int FROM rag.indexed_files`);
}

isolated function totalChunks(IndexedFile[] files) returns int =>
    files.reduce(isolated function(int sum, IndexedFile file) returns int => sum + file.chunkCount, 0);

isolated function indexPdf(drive:Client driveClient, DriveFile file) returns int|error {
    drive:FileContent content = check driveClient->getFileContent(file.id);
    string tempPath = check file:createTemp(".pdf");
    int|error result = ingestPdf(tempPath, content.content, file);
    error? removed = file:remove(tempPath);
    if removed is error {
        log:printWarn(string `Could not remove temp file for ${file.name}: ${removed.message()}`);
    }
    return result;
}

isolated function ingestPdf(string tempPath, byte[] bytes, DriveFile file) returns int|error {
    check io:fileWriteBytes(tempPath, bytes);
    ai:Document|ai:Document[] loaded = check (check new ai:TextDataLoader(tempPath)).load();
    ai:Document doc = loaded is ai:Document[] ? loaded[0] : loaded;
    doc.metadata = {fileName: file.name, "folder": file.folder};
    ai:Chunk[] chunks = check ai:chunkDocumentRecursively(doc, 800, 100);
    foreach ai:Chunk chunk in chunks {
        ai:Metadata base = chunk.metadata ?: {};
        base.fileName = file.name;
        base["folder"] = file.folder;
        base["fileId"] = file.id;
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
