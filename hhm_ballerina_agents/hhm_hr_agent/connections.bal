import ballerina/ai;
import ballerina/mcp.v2 as mcp;
import ballerinax/ai.azure;

configurable string hhmContextEngineUrl = ?;
configurable string hhmContextEngineToken = ?;

isolated class HhmContextEngineToolkit {
    *ai:McpBaseToolKit;
    private final mcp:StreamableHttpClient mcpClient;
    private final readonly & ai:ToolConfig[] tools;

    public isolated function init(string serverUrl, mcp:Implementation info = {name: "hhm-context-engine", version: "1.0.0"},
            *mcp:StreamableHttpClientConfig config) returns ai:Error? {
        do {
            self.mcpClient = check new mcp:StreamableHttpClient(serverUrl, config);
            self.tools = check ai:getPermittedMcpToolConfigs(self.mcpClient, info, self.callTool).cloneReadOnly();
        } on fail error e {
            return error ai:Error("Failed to initialize MCP toolkit", e);
        }
    }

    public isolated function getTools() returns ai:ToolConfig[] => self.tools;

    @ai:AgentTool
    public isolated function callTool(mcp:CallToolParams params) returns mcp:CallToolResult|error {
        return self.mcpClient->callTool(params);
    }
}

final azure:OpenAiModelProvider azureOpenAiModelProvider = check new (azureOpenAiServiceUrl, azureOpenAiApiKey,
        azureOpenAiDeploymentId, azureOpenAiApiVersion == "" ? () : azureOpenAiApiVersion,
        apiType = azureOpenAiApiType);

final HhmContextEngineToolkit hhmContextEngineToolkit = check new (hhmContextEngineUrl,
        protocolMode = "legacy", httpConfig = {auth: {token: hhmContextEngineToken}, timeout: 120});
