import ballerinax/ai.azure;

configurable string azureOpenAiServiceUrl = ?;
configurable string azureOpenAiApiKey = ?;
configurable string azureOpenAiDeploymentId = ?;
configurable string azureOpenAiApiVersion = "";
configurable azure:ApiType azureOpenAiApiType = azure:CHAT_COMPLETIONS;
configurable string azureEmbeddingDeploymentId = ?;
configurable string azureEmbeddingApiVersion = "";

configurable int chatPort = 8001;

configurable string salesforceBaseUrl = ?;
configurable string salesforceClientId = ?;
configurable string salesforceClientSecret = ?;

configurable string postgresHost = "localhost";
configurable int postgresPort = 5434;
configurable string postgresDatabase = "hhm";
configurable string postgresUser = "hhm_reader";
configurable string postgresPassword = ?;

configurable string sfApiHost = ?;
configurable string sfCompanyId = ?;
configurable string sfUsername = ?;
configurable string sfPassword = ?;

configurable string googleClientId = ?;
configurable string googleClientSecret = ?;
configurable string googleRefreshToken = ?;
configurable string calendarId = "";
configurable string driveFolderId = "";
