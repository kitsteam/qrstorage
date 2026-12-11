defmodule Qrstorage.Services.AudioStorageKeyBackfill do
  @moduledoc """
  Moves audio files that are still stored under their qr code id (legacy) to a random storage key.

  Per qr code: copy the (still encrypted) object to the new key, save the key in the database, then delete the old
  object. The run is idempotent and resumable: only codes without an `audio_storage_key` are processed. If a run
  crashes between copy and database update, the copy under the unused new key is orphaned; the next run retries
  with a fresh key.

  Called from the migration `BackfillAudioStorageKeys` (see docs/adr/0003). Because it runs from a migration, it
  only uses schemaless queries on the `qrcodes` table, so it keeps working when the `QrCode` schema changes later.
  """
  import Ecto.Query

  alias Qrstorage.QrCodes.QrCode
  alias Qrstorage.Repo
  alias Qrstorage.Services.ObjectStorage.ObjectStorageService
  alias Qrstorage.Services.StorageService

  require Logger

  @batch_size 100

  def run do
    Logger.info("Starting audio storage key backfill")
    result = process_batches(%{migrated: 0, failed: 0})
    Logger.info("Finished audio storage key backfill: #{inspect(result)}")
    result
  end

  defp process_batches(acc) do
    # codes that failed stay without key, so we only loop while a batch makes progress:
    case legacy_codes() do
      [] ->
        acc

      codes ->
        batch = Enum.reduce(codes, %{migrated: 0, failed: 0}, &count(migrate(&1), &2))
        acc = %{migrated: acc.migrated + batch.migrated, failed: acc.failed + batch.failed}
        if batch.migrated == 0, do: acc, else: process_batches(acc)
    end
  end

  defp count(:ok, acc), do: %{acc | migrated: acc.migrated + 1}
  defp count(:error, acc), do: %{acc | failed: acc.failed + 1}

  # Oldest tts codes keep their audio in the `audio_file` db column and have no object to move. The controller serves
  # them from the column, so they are excluded here.
  defp legacy_codes do
    Repo.all(
      from q in "qrcodes",
        where:
          is_nil(q.audio_storage_key) and
            (q.content_type == "recording" or (q.content_type == "audio" and q.tts and is_nil(q.audio_file))),
        order_by: q.inserted_at,
        limit: ^@batch_size,
        select: %{
          id: type(q.id, Ecto.UUID),
          content_type: q.content_type,
          audio_file_type: q.audio_file_type
        }
    )
  end

  defp migrate(code) do
    qr_code = %QrCode{id: code.id, audio_file_type: code.audio_file_type}
    type = type_for(code)
    old_path = StorageService.object_path(qr_code, type)
    key = StorageService.generate_storage_key()
    new_path = StorageService.object_path(%{qr_code | audio_storage_key: key}, type)
    bucket = System.fetch_env!("OBJECT_STORAGE_BUCKET")

    with {:ok, %{status_code: 200, body: body}} <- ObjectStorageService.get_object(bucket, old_path),
         {:ok, _} <- ObjectStorageService.put_object(bucket, new_path, body, opts(code, type)),
         :ok <- save_key(code.id, key) do
      delete_old(bucket, old_path)
      :ok
    else
      error ->
        Logger.error("Audio storage key backfill failed for #{qr_code.id}: #{inspect(error)}")
        :error
    end
  end

  defp save_key(id, key) do
    {1, _} =
      Repo.update_all(
        from(q in "qrcodes",
          where: q.id == type(^id, Ecto.UUID),
          update: [set: [audio_storage_key: type(^key, Ecto.UUID)]]
        ),
        []
      )

    :ok
  end

  defp delete_old(bucket, old_path) do
    case ObjectStorageService.delete_all_objects(bucket, [old_path]) do
      {:error, error} ->
        Logger.error("Old audio object not deleted, remove manually: #{old_path} #{inspect(error)}")

      _ ->
        :ok
    end
  end

  defp type_for(%{content_type: "recording"}), do: "recording"
  defp type_for(%{content_type: "audio"}), do: "tts"

  defp opts(code, type) do
    content_type = if code.audio_file_type == "audio/webm", do: "audio/webm", else: "audio/mp3"
    %{meta: %{"qr-code-content-type" => type}, content_type: content_type}
  end
end
