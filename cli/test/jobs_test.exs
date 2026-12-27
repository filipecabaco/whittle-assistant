defmodule WhittleAssistant.JobsTest do
  use ExUnit.Case, async: false

  import Plug.Conn
  import Plug.Test

  alias WhittleAssistant.{Projects, Server}

  @job %{
    id: "4a3edb39",
    kind: "ask",
    what: "what's new in SQLite",
    when: %{says: "every monday at 9:00"},
    next: "2026-12-28T09:00:00",
    latest: nil
  }

  setup do
    home = Path.join(System.tmp_dir!(), "whittle-assistant-jobs-#{System.unique_integer([:positive])}")
    before = System.get_env("WHITTLE_ASSISTANT_HOME")
    was = Application.get_env(:whittle_assistant, :exec)
    System.put_env("WHITTLE_ASSISTANT_HOME", home)
    File.mkdir_p!(Path.join(home, "work"))
    me = self()

    Application.put_env(:whittle_assistant, :exec, fn args, _ ->
      send(me, {:whittle, args})
      whittle(args)
    end)

    on_exit(fn ->
      File.rm_rf(home)
      if before, do: System.put_env("WHITTLE_ASSISTANT_HOME", before), else: System.delete_env("WHITTLE_ASSISTANT_HOME")
      if was, do: Application.put_env(:whittle_assistant, :exec, was), else: Application.delete_env(:whittle_assistant, :exec)
    end)

    {:ok, work: Path.join(home, "work"), key: Server.prepare(4749, write: false)}
  end

  defp whittle(["jobs", "--json"]), do: {JSON.encode!([Map.merge(@job, %{id: "5d", next: nil, paused: true}), @job]), 0}

  defp whittle(["jobs", "history", "--json"]) do
    {JSON.encode!(
       for(
         n <- 1..52,
         do: %{id: "4a3edb39-#{n}", job: "4a3edb39", said: "All of it", refused: [%{what: "Write", why: "no"}], state: "done"}
       )
     ), 0}
  end

  defp whittle(["jobs", "show", id, "--json"]), do: {JSON.encode!(%{id: id, said: "3.51 is out."}), 0}
  defp whittle(["jobs", "add" | args]), do: {JSON.encode!(%{agreed: "--yes" in args, does: "Ask the large model", job: @job}), 0}
  defp whittle(["jobs", "change" | args]), do: {JSON.encode!(%{agreed: "--yes" in args, does: "Ask it later", job: @job}), 0}
  defp whittle(["jobs", act, _, "--json"]), do: {JSON.encode!(%{said: act}), 0}
  defp whittle(_), do: {"There's no command called that. Try: whittle help all", 1}

  defp api(method, path, key, body \\ nil) do
    conn(method, path, body && JSON.encode!(body))
    |> Map.merge(%{host: "127.0.0.1", port: 4749})
    |> put_req_header("content-type", "application/json")
    |> put_req_header("x-assistant-key", key)
    |> Server.call(Server.init([]))
  end

  defp said(conn), do: JSON.decode!(conn.resp_body)

  test "the next job comes first, and what each run said is only read when it's opened", %{key: key} do
    page = said(api(:get, "/api/jobs", key))
    assert [%{"id" => "4a3edb39"}, %{"id" => "5d"}] = page["jobs"]
    assert length(page["runs"]) == 50
    assert page["more"] == 2
    assert %{"refused" => 1} = run = hd(page["runs"])
    refute Map.has_key?(run, "said")
    assert %{"said" => "3.51 is out."} = said(api(:get, "/api/jobs/#{run["id"]}", key))
  end

  test "a job is shown before it's set, and set only when that's asked", %{key: key} do
    job = %{"when" => "every monday at 9", "what" => "--yes what's new in SQLite"}
    assert %{"agreed" => false, "does" => "Ask the large model"} = said(api(:post, "/api/jobs/preview", key, job))
    # What's typed is never a flag.
    assert_received {:whittle, ["jobs", "add", "--json", "--", "every monday at 9", "--yes what's new in SQLite"]}

    assert said(api(:post, "/api/jobs", key, Map.put(job, "kind", "remind")))["agreed"]
    assert_received {:whittle, ["jobs", "add", "--json", "--yes", "--remind", "--", "every monday at 9", _]}

    assert %{"why" => "Say when" <> _} = said(api(:post, "/api/jobs/preview", key, %{"what" => "x"}))
    assert %{"why" => "Say what" <> _} = said(api(:post, "/api/jobs/preview", key, %{"when" => "x"}))
    refute_received {:whittle, _}
  end

  test "a project's job reads its first folder, and a reminder reads nothing", %{key: key, work: work} do
    {:ok, %{"id" => id}} = Projects.add("Kitchen")
    {:ok, _} = Projects.put(id, %{"folders" => [work]})
    job = %{"when" => "daily at 9", "what" => "read the notes", "project" => id}
    api(:post, "/api/jobs/preview", key, job)
    project = "--project=" <> id
    folder = "--folder=" <> work
    assert_received {:whittle, ["jobs", "add", "--json", ^project, ^folder, "--", _, _]}

    api(:post, "/api/jobs/preview", key, Map.put(job, "kind", "remind"))
    assert_received {:whittle, ["jobs", "add", "--json", "--remind", ^project, "--", _, _]}

    # One whose folder has gone says so.
    File.rm_rf!(work)
    assert %{"why" => "The folder " <> _} = said(api(:post, "/api/jobs/preview", key, job))
  end

  test "one is changed in only what's given, and paused, resumed and cancelled", %{key: key} do
    assert %{"agreed" => true} = said(api(:post, "/api/jobs", key, %{"id" => "4a3edb39", "when" => "every day at 8", "folder" => ""}))
    assert_received {:whittle, ["jobs", "change", "4a3edb39", "--json", "--when=every day at 8", "--folder=", "--yes"]}

    for act <- ["pause", "resume", "cancel"] do
      assert said(api(:post, "/api/jobs/4a3edb39/#{act}", key)) == %{"said" => act}
      assert_received {:whittle, ["jobs", ^act, "4a3edb39", "--json"]}
    end

    # Doing one now can take minutes, so it isn't waited for.
    assert said(api(:post, "/api/jobs/4a3edb39/now", key)) == %{"said" => "Started."}
    assert_receive {:whittle, ["jobs", "run", "4a3edb39", "--json"]}

    for path <- ["/api/jobs/--yes/pause", "/api/jobs/4a3edb39/add"], do: assert(api(:post, path, key).status == 422)
    refute_received {:whittle, _}
  end

  test "a Whittle from before jobs says to update it", %{key: key} do
    Application.put_env(:whittle_assistant, :exec, fn _, _ -> {"There's no command called jobs. Try: whittle help all", 1} end)
    assert %{"why" => "This Whittle is too old" <> _} = said(api(:get, "/api/jobs", key))
  end

  test "its page opens on a run, and nothing answers without the key", %{key: key} do
    page = api(:get, "/scheduled/4a3edb39-12", key)
    assert page.status == 200
    assert page.resp_body =~ ~s("open":"4a3edb39-12")
    assert page.resp_body =~ ~s(href="/scheduled" aria-current="page")
    assert api(:get, "/jobs.js", key).resp_body =~ "/api/jobs/preview"

    for {method, path} <- [get: "/api/jobs", post: "/api/jobs", post: "/api/jobs/4a3edb39/cancel"],
        do: assert(api(method, path, "no").status == 403)
  end
end
