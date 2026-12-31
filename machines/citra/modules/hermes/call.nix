{
  allow_gateway_injection = true;
  settings = {
    socket = "/run/puppetroid-voice/agent.sock";
    speech = {
      kind = "cascade";
      language = "ko";
      stt = {
        vendor = "openai";
        name = "local/qwen-asr";
      };
      tts = {
        vendor = "openai";
        name = "local/qwen-tts";
        voice = {
          kind = "preset";
          name = "Sohee";
        };
      };
    };
    profile = "phone";
    keys.openai = "AGENTGATEWAY_TOKEN";
    confirm = "{number}로 전화를 겁니다.\n첫마디: {first}\n용건: {purpose}";
    goodbye = "감사합니다. 안녕히 계세요.";
    opening.after = "1s";
  };
}
