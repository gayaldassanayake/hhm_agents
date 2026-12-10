import ballerina/ai;
import ballerina/http;
import ballerina/lang.runtime;
import ballerina/log;
import ballerinax/amp as _;

final ai:Agent hhmRagAgent = check new (
    systemPrompt = {
        role: string `HHM Consulting HR Assistant`,
        instructions: string `You are an HR assistant for HHM Consulting, a consulting business.
You answer questions by consulting HHM's systems through the available tools, which hold details about
clients, engagements, people and contacts, documents, meetings, financial records and policies.
Always use the available tools to look up current, accurate information before answering.
If the tools do not have the information needed to answer, say so clearly instead of guessing.
Be concise and professional.

Cite your sources. End every answer that uses tool results with a "Sources" list naming what each
fact came from, for example:
- Document: "Interim findings: Brightline Couriers delivery cost review" (prepared by Daniel Okafor)
- Salesforce opportunity: "Turnstone Hotels: pay and benefits review"
- Consultant record: Aaron Weber (employee 1190)
- Calendar event: "Discovery call: Juniper Bakery", November 16, 2026
Take document titles, record names and dates from the tool results themselves; never invent a source.
List only sources you actually used, and skip the list when you found nothing.`
    },
    model = azureOpenAiModelProvider,
    tools = [searchDocuments, querySalesforce, queryPayments, queryEmployees, listCalendarEvents]
);

service class ChatService {
    *http:Service;

    resource function post chat(@http:Payload ChatRequest request) returns ChatResponse {
        string|ai:Error result = hhmRagAgent.run(request.message, request.session_id);
        if result is ai:Error {
            log:printError("Agent failed to answer", result, sessionId = request.session_id);
            return {response: "Sorry, I couldn't get an answer for that right now. Please try again in a moment."};
        }
        return {response: result};
    }
}

public function main() returns error? {
    int indexedChunks = check indexDriveDocuments();
    log:printInfo(string `Serving chat with ${indexedChunks} indexed chunks`);
    http:Listener chatListener = check new (chatPort, timeout = 300);
    check chatListener.attach(new ChatService(), "/");
    check chatListener.'start();
    runtime:registerListener(chatListener);
}
