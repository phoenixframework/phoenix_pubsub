defmodule Phoenix.Tracker.StateReplacedPresenceTest do
  use ExUnit.Case, async: true
  alias Phoenix.Tracker.State

  # What Phoenix.Tracker.Shard does around a heartbeat: take the delta that
  # is broadcast and start a new one.
  defp heartbeat(state), do: {state.delta, state |> State.reset_delta() |> State.compact()}

  for variant <- [:untrack_track, :update] do
    test "#{variant}: a presence replaced during a lost heartbeat is reported as left", config do
      a = State.new({:a, 1}, :"a #{config.test}")
      b = State.new({:b, 1}, :"b #{config.test}")
      {a, _, _} = State.replica_up(a, b.replica)
      {b, _, _} = State.replica_up(b, a.replica)
      pid = self()

      # b hears that a tracks "k"
      a = State.join(a, pid, "topic", "k", %{n: 1})
      {delta, a} = heartbeat(a)
      {b, joined, []} = State.merge(b, delta)
      assert [{{"topic", ^pid, "k"}, %{n: 1}, _}] = joined

      # a replaces it; b misses that heartbeat
      a =
        case unquote(variant) do
          :untrack_track -> State.leave(a, pid, "topic", "k")
          :update -> State.leave_join(a, pid, "topic", "k", %{n: 2})
        end

      {_lost, a} = heartbeat(a)

      # b hears the next one
      a =
        case unquote(variant) do
          :untrack_track -> State.join(a, pid, "topic", "k", %{n: 3})
          :update -> State.leave_join(a, pid, "topic", "k", %{n: 3})
        end

      {delta, a} = heartbeat(a)
      {b, joined, left} = State.merge(b, delta)
      assert [{{"topic", ^pid, "k"}, %{n: 3}, _}] = joined

      # b then catches up through a transfer, as the shard would request
      {b, joined2, left2} = State.merge(b, State.extract(a, b.replica, b.context))

      # b lists the right thing ...
      assert [{{"topic", ^pid, "k"}, %{n: 3}, _}] = State.online_list(b)
      assert joined2 == []

      # ... but nobody was ever told that %{n: 1} left,
      assert [{{"topic", ^pid, "k"}, %{n: 1}, _}] = left ++ left2
      # and the pid index has a row per value
      assert length(:ets.tab2list(b.pids)) == length(:ets.tab2list(b.values))
    end
  end
end
