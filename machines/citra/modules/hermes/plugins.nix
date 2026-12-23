{ vars, aiPkgs }:
{
  hindsight = {
    source = "${aiPkgs.hindsight-client.src}/hindsight-integrations/hermes";
    pythonPackages = [ aiPkgs.hindsight-client ];
    isMemoryProvider = true;
    environment = profile: { HINDSIGHT_BANK_ID = profile; };
    secrets.HINDSIGHT_API_KEY = vars.hindsight.files.api-key;
  };
}
