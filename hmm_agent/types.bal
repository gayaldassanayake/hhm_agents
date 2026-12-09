// Agent Manager's Chat Agent contract sends session_id and reads response; the WSO2 Cloud chat sends sessionId and reads message.
type ChatRequest record {
    string message;
    string session_id?;
    string sessionId?;
};

type ChatResponse record {|
    string response;
    string message;
|};
