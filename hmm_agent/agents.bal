import ballerina/ai;
import ballerina/http;
import ballerina/log;

final ai:Agent hmmConsultingAgent = check new (
    systemPrompt = {
        role: string `HHM Consulting Assistant`,
        instructions: string `You are an assistant for HHM Consulting, a consulting business.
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
    model = check ai:getDefaultModelProvider(),
    tools = [hmmContextEngineToolkit]
);

listener ai:Listener hmmConsultingAgentListener = new (listenOn = check http:getDefaultListener());

service /hmm\-consulting\-agent on hmmConsultingAgentListener {
    resource function post chat(@http:Payload ai:ChatReqMessage request) returns ai:ChatRespMessage {
        string|ai:Error result = hmmConsultingAgent.run(request.message, request.sessionId);
        if result is ai:Error {
            log:printError("Agent failed to answer", result, sessionId = request.sessionId);
            return {message: "Sorry, I couldn't get an answer for that right now. Please try again in a moment."};
        }
        return {message: result};
    }
}
