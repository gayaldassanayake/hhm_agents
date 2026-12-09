import ballerinax/ai.azure;

configurable string azureOpenAiServiceUrl = ?;
configurable string azureOpenAiApiKey = ?;
configurable string azureOpenAiDeploymentId = ?;
configurable string azureOpenAiApiVersion = "";
configurable azure:ApiType azureOpenAiApiType = azure:CHAT_COMPLETIONS;
configurable int chatPort = 8000;
