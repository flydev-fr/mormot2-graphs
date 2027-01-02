/// what the pages where a user connects an agent say
// - part of the mormot2-graphs project
unit harness.serv.oauth.text;

{
  *****************************************************************************

    Every text of harness.serv.oauth.page and of harness.serv.oauth which a
    user reads in a browser: this is the unit to translate, and OAUTH_LANG is
    the language it is written in. A % is replaced by what the comment says.

  *****************************************************************************
}

interface

{$I mormot.defines.inc}

uses
  mormot.core.base,
  harness.serv.graph.mcp.tool;

const
  /// the language of these texts, for the browser
  OAUTH_LANG = 'en';

  /// the title of the window: % is the name of the server
  TXT_WINDOW = 'Connect an agent - %';

  /// who asks
  TXT_ASKING = 'Asking for access';
  TXT_NO_NAME = 'An agent without a name';
  // % is the host which published it
  TXT_FROM = 'from %';
  TXT_UNPROVED = 'not verified';
  TXT_UNPROVED_WHY = 'This agent registered by itself: nothing proves its name.';
  // % is the host the browser goes back to
  TXT_BACK = 'Sends you back to %';

  /// the sign-in
  TXT_SIGNIN = 'Sign in to connect an agent';
  TXT_USER = 'User name';
  TXT_PASSWORD = 'Password';
  TXT_SIGNIN_DO = 'Sign in';
  TXT_SIGNIN_NOTE = 'Your password stays on this server: the agent never sees ' +
    'it. If you are not connecting an agent right now, close this window.';
  TXT_REFUSED = 'This name and this password are not accepted. After several ' +
    'failures, a name has to wait a quarter of an hour.';
  TXT_TOO_MANY = 'Too many tries. Wait a minute, then try again.';

  /// the choice
  TXT_CONSENT = 'Allow this agent?';
  // % is the user, then its role
  TXT_SIGNED_IN = 'Signed in as % (%)';
  TXT_AGAIN = 'This agent is already connected: what you choose here replaces ' +
    'what you chose before.';
  // % is the name of the agent, then where it is from
  TXT_WANTS = '% (%) wants to';
  TXT_SCOPE: array[TGraphMcpScope] of RawUtf8 = (
    'Read your graphs and their runs',
    'Change your graphs, as drafts you approve',
    'Start the graphs you allow',
    '', '', '');
  TXT_SCOPE_MORE: array[TGraphMcpScope] of RawUtf8 = (
    'The values of the secrets are hidden.',
    'Before you approve one, it can only compute and call public addresses.',
    'And harmless ones which it wrote itself.',
    '', '', '');
  // % is the role of the user
  TXT_ROLE_LACKS = 'Your role (%) does not allow this: it will have no effect.';
  TXT_WHICH = 'With which graphs';
  TXT_ALL = 'All the graphs I see';
  TXT_ALL_MORE = 'Also the ones made later.';
  TXT_CHOSEN = 'Only the ones I choose';
  TXT_CHOSEN_MORE = 'It does not know that there are others, and makes no new one.';
  TXT_NO_GRAPH = 'There is no graph yet.';
  TXT_NEVER = 'It can never approve, publish, share or delete a graph, nor ' +
    'read a secret. You can disconnect it at any time in the editor.';
  TXT_ALLOW = 'Allow';
  TXT_DENY = 'Deny';
  TXT_NO_SCOPE = 'Check at least one thing it may do, or deny.';
  TXT_NO_REACH = 'Choose all your graphs, or check at least one.';

  /// once it was answered: % is the name of the agent
  TXT_DONE = 'Agent connected';
  TXT_DONE_MORE = '% can now use your graphs, as you chose.';
  TXT_DENIED = 'Access denied';
  TXT_DENIED_MORE = '% was given nothing.';
  TXT_CLOSE = 'You can close this window.';
  // % is the host the browser goes back to
  TXT_GO_BACK = 'Go back to %';

  /// what went wrong
  TXT_AGAIN_TITLE = 'Start again';
  TXT_OLD = 'This page is too old, or was already answered. Go back to the ' +
    'agent and connect it again. The browser has to accept the cookies of ' +
    'this server.';
  TXT_NOBODY = 'Nobody is signed in here. Go back to the agent and connect it ' +
    'again.';
  TXT_TOO_LONG = 'This took too long. Go back to the agent and connect it again.';
  TXT_STOPPED = 'Refused';
  TXT_NOT_OURS = 'This form does not come from a page of this server.';
  TXT_TOO_BIG = 'This form is too long.';
  TXT_NOTHING = 'Nothing here';
  TXT_ONLY_FORMS = 'This address is only for the forms of this server.';
  TXT_SLOW = 'Too many tries';
  TXT_SLOW_MORE = 'Wait a minute, then connect the agent again.';


implementation

end.
