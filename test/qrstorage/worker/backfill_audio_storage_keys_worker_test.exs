defmodule Qrstorage.Worker.BackfillAudioStorageKeysWorkerTest do
  use Qrstorage.DataCase
  use Qrstorage.StorageCase
  use Oban.Testing, repo: Qrstorage.Repo

  alias Qrstorage.QrCodes.QrCode
  alias Qrstorage.Repo
  alias Qrstorage.Worker.BackfillAudioStorageKeysWorker

  test "perform/1 migrates legacy audio files" do
    qr_code =
      Repo.insert!(%QrCode{
        text: "a",
        content_type: :recording,
        dots_type: :dots,
        audio_file_type: "audio/webm",
        delete_after_months: 1
      })

    Qrstorage.Services.ObjectStorage.ObjectStorageServiceMock
    |> expect(:get_object, fn _bucket, _path -> {:ok, %{status_code: 200, body: "encrypted"}} end)
    |> expect(:put_object, fn _bucket, _path, _body, _opts -> {:ok, %{status_code: 200}} end)
    |> expect(:delete_all_objects, fn _bucket, _paths -> {:ok, [%{body: "ok"}]} end)

    assert :ok = perform_job(BackfillAudioStorageKeysWorker, %{})
    assert Repo.get!(QrCode, qr_code.id).audio_storage_key != nil
  end

  test "perform/1 returns :ok when a file cannot be migrated" do
    Repo.insert!(%QrCode{text: "a", content_type: :recording, dots_type: :dots, delete_after_months: 1})

    Qrstorage.Services.ObjectStorage.ObjectStorageServiceMock
    |> expect(:get_object, fn _bucket, _path -> {:ok, %{status_code: 404, body: ""}} end)

    assert :ok = perform_job(BackfillAudioStorageKeysWorker, %{})
  end

  test "the job runs in the dedicated backfill queue" do
    opts = BackfillAudioStorageKeysWorker.new(%{}).changes
    assert opts.queue == "backfill"
    assert opts.max_attempts == 3
  end
end
