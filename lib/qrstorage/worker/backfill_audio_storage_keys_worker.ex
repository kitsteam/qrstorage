defmodule Qrstorage.Worker.BackfillAudioStorageKeysWorker do
  @moduledoc """
  Moves audio files that are still stored under the qr code id to a random storage key
  (see `Qrstorage.Services.AudioStorageKeyBackfill` and docs/adr/0003).

  Enqueued on application start. The `unique` option makes sure only one job is queued or running at a time, even
  with several instances. Without legacy codes left the job is a cheap no-op.
  """
  use Oban.Worker,
    queue: :backfill,
    max_attempts: 3,
    unique: [period: :infinity, states: [:available, :scheduled, :executing, :retryable]]

  alias Qrstorage.Services.AudioStorageKeyBackfill

  require Logger

  @impl Oban.Worker
  def perform(_job) do
    case AudioStorageKeyBackfill.run() do
      %{failed: 0} ->
        :ok

      %{failed: failed} ->
        # failures are logged per qr code. They are retried on the next application start.
        Logger.warning("Audio storage key backfill finished with #{failed} failed qr codes")
        :ok
    end
  end

  @doc "Enqueues the backfill. Safe to call repeatedly."
  def enqueue do
    %{} |> new() |> Oban.insert()
  rescue
    error ->
      Logger.error("Audio storage key backfill not enqueued: #{Exception.message(error)}")
      {:error, error}
  end
end
