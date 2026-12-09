// Agent Manager's Chat Agent contract: it sends session_id, message and context, and reads response.
type ChatRequest record {
    string session_id;
    string message;
};

type ChatResponse record {|
    string response;
|};
