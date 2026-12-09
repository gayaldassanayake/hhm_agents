import ballerina/http;
import ballerinax/ai.azure;
import ballerinax/postgresql;
import ballerinax/postgresql.driver as _;
import ballerinax/salesforce;

final azure:OpenAiModelProvider azureOpenAiModelProvider = check new (azureOpenAiServiceUrl, azureOpenAiApiKey,
        azureOpenAiDeploymentId, azureOpenAiApiVersion == "" ? () : azureOpenAiApiVersion,
        apiType = azureOpenAiApiType);

final salesforce:Client salesforceClient = check new ({
    baseUrl: salesforceBaseUrl,
    auth: {
        clientId: salesforceClientId,
        clientSecret: salesforceClientSecret,
        tokenUrl: salesforceBaseUrl + "/services/oauth2/token"
    }
});

final postgresql:Client postgresClient = check new (postgresHost, postgresUser, postgresPassword,
        postgresDatabase, postgresPort);

final http:Client successFactorsClient = check new ("https://" + sfApiHost, auth = {
    username: sfUsername + "@" + sfCompanyId,
    password: sfPassword
});

final http:Client calendarClient = check new ("https://www.googleapis.com/calendar/v3", auth = {
    clientId: googleCalendarClientId,
    clientSecret: googleCalendarClientSecret,
    refreshUrl: "https://oauth2.googleapis.com/token",
    refreshToken: googleCalendarRefreshToken
});

final azure:EmbeddingProvider azureEmbeddingProvider = check new (azureOpenAiServiceUrl, azureOpenAiApiKey,
        azureEmbeddingApiVersion == "" ? () : azureEmbeddingApiVersion, azureEmbeddingDeploymentId,
        retryConfig = {count: 3, interval: 2, backOffFactor: 2, statusCodes: [429, 500, 502, 503, 504]});
