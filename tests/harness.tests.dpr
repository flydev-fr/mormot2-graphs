/// regression tests runner
program harness.tests;

{$I mormot.defines.inc}

{$ifdef OSWINDOWS}
  {$apptype console}
{$endif OSWINDOWS}

uses
  {$I mormot.uses.inc}
  sysutils,
  mormot.core.base,
  mormot.core.os,
  mormot.core.log,
  mormot.core.test,
  mormot.db.raw.sqlite3.static,
  test.harness.tree,
  test.harness.store,
  test.harness.agent,
  test.harness.agent.talk,
  test.harness.flow,
  test.harness.improve,
  test.harness.native,
  test.harness.cli,
  test.harness.cli.talk,
  test.harness.monitor,
  test.harness.graph,
  test.harness.graph.nodes,
  test.harness.graph.agents,
  test.harness.agent.version,
  test.harness.swarm.version,
  test.harness.agent.delegation,
  test.harness.agent.output,
  test.harness.agent.finalize,
  test.harness.graph.catalogue,
  test.harness.graph.swarms,
  test.harness.graph.swarmnode,
  test.harness.graph.swarmserver,
  test.harness.graph.toolgate,
  test.harness.graph.conversations,
  test.harness.graph.conversationserver,
  test.harness.conversation.store,
  test.harness.conversation,
  test.harness.graph.toolruns,
  test.harness.graph.toolpolicy,
  test.harness.agent.graphtool,
  test.harness.graph.contracts,
  test.harness.graph.mcp,
  test.harness.graph.service,
  test.harness.graph.version,
  test.harness.graph.approval,
  test.harness.graph.runs,
  test.harness.graph.triggers,
  test.harness.graph.secrets,
  test.harness.graph.tokens,
  test.harness.graph.server,
  test.harness.graph.daemon,
  test.harness.graph.mcp.server,
  test.harness.graph.mcp.write,
  test.harness.graph.mcp.toolbox,
  test.harness.graph.improvement,
  test.harness.graph.improvementrpc,
  test.harness.graph.improvementstore,
  test.harness.graph.capture,
  test.harness.graph.workbench,
  test.harness.graph.campaign,
  test.harness.graph.builder,
  test.harness.graph.oauth,
  test.harness.graph.oauth.change,
  test.harness.graph.guard;

type
  THarnessTests = class(TSynTestsLogged)
  published
    procedure Domain;
    procedure Infrastructure;
    procedure Agents;
    procedure Orchestration;
    procedure Improvement;
  end;

procedure THarnessTests.Domain;
begin
  AddCase([TTestTree]);
end;

procedure THarnessTests.Infrastructure;
begin
  AddCase([TTestStore, TTestFolder]);
end;

procedure THarnessTests.Agents;
begin
  AddCase([TTestTools, TTestSession, TTestSessionTalk, TTestProcess,
    TTestSwarmVersion, TTestAgentDelegation,
    TTestConversationStore, TTestConversation, TTestGraphConversations, TTestGraphConversationServer,
    TTestAgentVersion, TTestAgentOutput, TTestAgentFinalize]);
end;

procedure THarnessTests.Orchestration;
begin
  AddCase([TTestFlow, TTestGraph, TTestGraphNodes, TTestGraphAgents,
    TTestGraphSwarmNode, TTestGraphSwarms,
    TTestGraphCatalogue, TTestGraphContracts,
    TTestGraphMcp, TTestGraphService, TTestGraphVersions, TTestGraphApproval,
    TTestGraphRuns, TTestGraphTriggers, TTestGraphSecrets, TTestGraphTokens,
    TTestGraphServer, TTestGraphSwarmServer, TTestGraphToolGate,
    TTestGraphToolRuns, TTestAgentGraphTool, TTestGraphToolPolicy,
    TTestGraphDaemon, TTestGraphMcpServer,
    TTestGraphImprovement, TTestGraphImprovementRpc,
    TTestGraphImprovementStore,
    TTestGraphCapture,
    TTestGraphWorkbench,
    TTestGraphCampaign,
    TTestGraphMcpWrite, TTestGraphMcpToolbox, TTestGraphBuilder, TTestGraphOAuth,
    TTestGraphOAuthChange, TTestGraphGuard]);
end;

procedure THarnessTests.Improvement;
begin
  AddCase([TTestReference, TTestImprover, TTestNative,
    TTestCli, TTestCliTalk, TTestMonitor]);
end;

begin
  SetExecutableVersion('0.1.0');
  // what went wrong only: --test Class.Method --verbose logs everything
  THarnessTests.RunAsConsole('Harness Tests', [sllWarning, sllLastError,
    sllError, sllException, sllExceptionOS, sllFail]);
end.
