/// the registration of the kinds of nodes
// - part of the mormot2-graphs project
unit harness.app.nodes;

{
  *****************************************************************************

    Each family has its own unit, and this one registers them:
    - harness.app.nodes.trigger: manual, schedule and webhook triggers
    - harness.app.nodes.logic: condition, switch, merge, map, filter,
      compose, wait, stop
    - harness.app.nodes.http: http.request, and the oauth2 tokens
    - harness.app.nodes.mail: email.send, gmail and its trigger
    - harness.app.nodes.files: file.read, file.write, speech
    - harness.app.nodes.agent: agent
    - harness.app.nodes.swarm: swarm
    - harness.app.mcp: mcp.call

  *****************************************************************************
}

interface

{$I mormot.defines.inc}

uses
  sysutils,
  harness.dom.graph.ports,
  harness.dom.graph.kinds,
  harness.app.stage,
  harness.app.nodes.trigger,
  harness.app.nodes.logic,
  harness.app.nodes.http,
  harness.app.nodes.mail,
  harness.app.nodes.files,
  harness.app.nodes.agent,
  harness.app.nodes.swarm,
  harness.app.mcp;

/// register the kinds which need a port or a folder
// - aMail may be nil, and aFilesRoot may be '': their kinds are then not
// available
// - with aHttp and a folder, a text can be said into a file
procedure RegisterPortNodes(aRegistry: TNodeRegistry; const aMail: IMailPort;
  const aFilesRoot: TFileName; const aHttp: IHttpPort = nil);

/// register the kinds which need no connector
// - aHttp or aStage may be nil: their kind is then not available
// - aPrograms lets the agent kind run through a program
// - aClients lets an agent node name its own provider of models, as the
// members of a swarm
procedure RegisterBaseNodes(aRegistry: TNodeRegistry; const aHttp: IHttpPort;
  aStage: TAgentStage; const aPrograms: TOnAgentProgram = nil;
  const aClients: TOnAgentClient = nil; const aModels: TOnAgentModels = nil);


implementation

procedure RegisterBaseNodes(aRegistry: TNodeRegistry; const aHttp: IHttpPort;
  aStage: TAgentStage; const aPrograms: TOnAgentProgram;
  const aClients: TOnAgentClient; const aModels: TOnAgentModels);
var
  http: THttpRequestNode;
  mail: TGmailNode;
  agent: TAgentNode;
  swarm: TSwarmNode;
  mcp: TMcpNode;
begin
  mail := nil;
  agent := nil;
  aRegistry.Register(TManualTriggerNode.Create);
  if aHttp <> nil then
  begin
    http := THttpRequestNode.Create(aHttp);
    aRegistry.Register(http);
    mail := TGmailNode.Create(aHttp, http);
    aRegistry.Register(mail);
  end;
  if aStage <> nil then
  begin
    agent := TAgentNode.Create(aStage);
    agent.Registry := aRegistry;
    agent.OnProgram := aPrograms;
    agent.OnClient := aClients;
    agent.OnModels := aModels;
    agent.SetHttp(aHttp);
    aRegistry.Register(agent);
    // its members have no program and no tools of a server
    swarm := TSwarmNode.Create(aStage);
    swarm.OnClient := aClients;
    aRegistry.Register(swarm);
  end;
  aRegistry.Register(TConditionNode.Create);
  aRegistry.Register(TComposeNode.Create);
  aRegistry.Register(TSwitchNode.Create);
  aRegistry.Register(TMergeNode.Create);
  aRegistry.Register(TMapNode.Create);
  aRegistry.Register(TFilterNode.Create);
  aRegistry.Register(TWaitNode.Create);
  aRegistry.Register(TStopNode.Create);
  aRegistry.Register(TScheduleTriggerNode.Create);
  aRegistry.Register(TWebhookTriggerNode.Create);
  if mail <> nil then
  begin
    aRegistry.Register(TGmailTriggerNode.Create(mail));
    mcp := TMcpNode.Create(aHttp, http);
    aRegistry.Register(mcp);
    if agent <> nil then
    begin
      // both live as long as the registry
      agent.OnTools := mcp.Toolbox;
      agent.OnChoices := mcp.Choices;
    end;
  end;
end;

procedure RegisterPortNodes(aRegistry: TNodeRegistry; const aMail: IMailPort;
  const aFilesRoot: TFileName; const aHttp: IHttpPort);
begin
  if (aHttp <> nil) and
     (aFilesRoot <> '') then
    aRegistry.Register(TSpeechNode.Create(aHttp, aFilesRoot));
  if aMail <> nil then
    aRegistry.Register(TEmailNode.Create(aMail));
  if aFilesRoot <> '' then
  begin
    aRegistry.Register(TFileReadNode.Create(aFilesRoot));
    aRegistry.Register(TFileWriteNode.Create(aFilesRoot));
  end;
end;

end.
