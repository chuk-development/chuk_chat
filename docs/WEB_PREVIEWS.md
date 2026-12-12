# Web previews and page reading

## From a message to an editable page

In a completed assistant reply, select **Preview** on an HTML, CSS or
JavaScript block. A whole HTML reply also gets this control. Code remains
available for copying. On phones the expand button opens a full-screen view.
On desktop it opens the right pane.

Use an HTML artifact for a page that needs further edits. Keep the HTML,
styles and scripts in one document. The artifact renderer restricts network
access and form submission. A standalone CSS block styles a sample card.
A JavaScript block gets an empty app element and a console output area.

In the desktop pane, turn on element selection and click a component.
The composer shows its CSS selector. Hover to inspect the reference and
send it with the requested change. Picking an element never sends a turn.
After a DOM update the selector may change. Select again if necessary.

## Live sites on desktop

Choose **+ → Web preview** and enter an HTTP(S) URL. A local development
address such as `localhost:3000` works on the machine running the app.
Linux uses [system WebKitGTK](LINUX_BUILDS.md) for embedded pages.
Opening a URL in an external browser leaves it outside model control.

Models with tool calling drive `web_preview` in the active chat. Open,
snapshot, click, type (with `submit: true` for Enter), submit and scroll
run at once, without a confirmation (CHAT-297, owner decision). Each turn
lists the chat's open tabs (title, URL, active tab) as a `[browser tabs]`
note, so "search X in Google" drives the open tab, not a web search.
Password, payment and other sensitive fields stay blocked. The snapshot contains selected document data, including CSS selectors.
It gives the model no general desktop or shell access. Treat page content
as untrusted. Closing a preview or changing the page invalidates pending
actions.

For code on a connected computer, `computer_write_file` accepts one
exact replacement using `old_str` and `new_str`. Read the file first.
The match must be unique and the file must fit within 8 MiB. Commands
continue to use the computer's existing execution permissions.

## Sidekicks

Use the Sidekick's own browser. The URL and project controls prepare
editable chat requests. Send the request to start a development server
bound to loopback in the workspace, inspect its job output and open it
in the same environment. The pane receives the existing encrypted browser
stream. The development server needs no public URL. Stop the background
job when finished. Element selection targets the main document of the
displayed session.

## Which machine reads a search result?

On Android and Linux, **Personalization → Web search → Read on this device**
applies to the signed-in account on that device. It starts off. After
consent, the app reads public text pages for `web_crawl` and the selected
results of `web_search`. Sites see the device's network address. The
model receives extracted text. The search provider still handles the query.

The client uses a bounded HTTP request without account headers, scripts
or subresources. It checks every redirect and refuses private addresses.
The limit is 1 MiB and 12 seconds per page. A JavaScript shell or unsupported
document may go to the server. An HTTP denial, rate limit or failed
device connection ends the attempt.

Sidekicks fetch on their own host. See the [Firecrawl Local setup](../agents/host/firecrawl/README.md)
for optional rendering and the separate paid fallback. Local reads use
compute and bandwidth. Search fees and model tokens can still apply.
