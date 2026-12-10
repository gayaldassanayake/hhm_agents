import ballerina/ai;
import ballerina/http;
import ballerina/log;
import ballerinax/amp as _;

final ai:Agent hhmConsultingAgent = check new (
    systemPrompt = {
        role: string `HHM Consulting HR Assistant`,
        instructions: string `You are an HR assistant for HHM Consulting, a consulting business.
You answer questions by consulting the HHM context engine, which holds details about
clients, engagements, people and contacts, documents, meetings, financial records and policies.
Always use the available tools to look up current, accurate information before answering.
If the context engine does not have the information needed to answer, say so clearly instead of guessing.
Be concise and professional.

Cite your sources. The tool returns numbered evidence items behind each answer. End every answer
that uses them with a "Sources" list naming what each fact came from, for example:
- Document: "Interim findings: Brightline Couriers delivery cost review" (prepared by Daniel Okafor)
- Salesforce opportunity: "Turnstone Hotels: pay and benefits review"
- Consultant record: Aaron Weber (employee 1190)
- Calendar event: "Discovery call: Juniper Bakery", November 16, 2026
Take document titles, record names and dates from the evidence text itself; never invent a source.
List only evidence you actually used, and skip the list when you found nothing.`
    },
    model = azureOpenAiModelProvider,
    tools = [hhmContextEngineToolkit]
);

service / on new http:Listener(chatPort, timeout = 300) {
    resource function post chat(@http:Payload ChatRequest request) returns ChatResponse|http:BadRequest {
        string? sessionId = request.session_id ?: request.sessionId;
        if sessionId is () {
            return {body: {message: "session_id or sessionId is required"}};
        }
        string|ai:Error result = hhmConsultingAgent.run(request.message, sessionId);
        if result is ai:Error {
            log:printError("Agent failed to answer", result, sessionId = sessionId);
            string fallback = "Sorry, I couldn't get an answer for that right now. Please try again in a moment.";
            return {response: fallback, message: fallback};
        }
        return {response: result, message: result};
    }
}
