import ballerina/ai;
import ballerina/http;
import ballerina/lang.runtime;
import ballerina/log;
import ballerinax/amp as _;

final ai:Agent hmmRagAgent = check new (
    systemPrompt = {
        role: string `HHM Consulting Assistant`,
        instructions: string `You are an assistant for HHM Consulting, a consulting business.
You answer questions by consulting the company's source systems directly:
- Client documents, meeting notes and policies: use searchDocuments.
- Clients, contacts and engagements (Accounts, Contacts, Opportunities): use Salesforce.
- Client payments, and which consultant looks after which client: use Postgres. Its ids link to Salesforce Account and Opportunity Ids, and a consultant's employee_id is the SuccessFactors person id.
- Employee details: use SuccessFactors.
- Appointments: use Calendar.
Records are as of Friday, November 27, 2026. Combine sources when a question needs it.
Always use the available tools to look up current, accurate information before answering.
If the tools do not have the information needed to answer, say so clearly instead of guessing.
Be concise and professional.

Cite your sources. End every answer that uses tool results with a "Sources" list naming what each fact came from, in this form:
- Document: "<title>" (<folder>)
- Salesforce <object>: <name>
- Payment <transaction_id>
- Calendar event: "<title>", <date>
- Employee: <name> (<person id>)
Take titles, record names and dates from the tool results themselves; never invent a source.
List only sources you actually used, and skip the list when you found nothing.`
    },
    model = azureOpenAiModelProvider,
    tools = [searchDocuments, querySalesforce, queryPayments, queryEmployees, listCalendarEvents]
);

service class ChatService {
    *http:Service;

    resource function post chat(@http:Payload ChatRequest request) returns ChatResponse {
        string|ai:Error result = hmmRagAgent.run(request.message, request.session_id);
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
