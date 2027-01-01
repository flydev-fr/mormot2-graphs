/// the structured answer an agent is asked for
// - part of the mormot2-graphs project
unit harness.dom.agent.output;

{
  *****************************************************************************

    - TAgentOutputPolicy: the schema and the rules the answer has to follow
    - TAgentOutputResult: the value which followed them
    - the limits of both

  *****************************************************************************
}

interface

{$I mormot.defines.inc}

uses
  mormot.core.base;

const
  /// how many times an agent may be asked to correct its answer, at most
  MAX_AGENT_REPAIRS = 3;
  /// the length of a schema, of rules and of an answer, in bytes
  MAX_AGENT_SCHEMA_SIZE = 32768;
  MAX_AGENT_RULES_SIZE = 8192;
  MAX_AGENT_ANSWER_SIZE = 262144;
  /// how many business rules a policy may hold
  MAX_AGENT_RULES = 32;
  /// how deep a schema may nest its properties and items
  MAX_AGENT_SCHEMA_DEPTH = 12;

type
  /// what the answer of an agent has to be
  // - Schema is a JSON Schema of an object, in the subset which
  // harness.app.agent.validation knows; empty, the answer is free text and
  // nothing else of the policy may be set
  // - Rules is a JSON array such as
  // $ [{"path":"invoice.total","op":"gte","value":0}]
  // - MaxRepairs is how many times a refused answer is sent back to be
  // corrected, 0..MAX_AGENT_REPAIRS
  TAgentOutputPolicy = record
    Schema, Rules: RawUtf8;
    MaxRepairs: integer;
  end;

  /// the answer which followed its policy
  // - Value is the object of the answer, unassigned without a policy
  // - Repairs is how many times the answer was sent back before it was right
  TAgentOutputResult = record
    Value: variant;
    Repairs: integer;
  end;


implementation

end.
