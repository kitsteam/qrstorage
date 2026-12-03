defmodule Qrstorage.Services.AudioStorageKeyBackfillTest do
  use Qrstorage.DataCase
  use Qrstorage.StorageCase

  alias Qrstorage.QrCodes.QrCode
  alias Qrstorage.Repo
  alias Qrstorage.Services.AudioStorageKeyBackfill

  defp legacy_recording do
    Repo.insert!(%QrCode{
      text: "a",
      content_type: :recording,
      dots_type: :dots,
      audio_file_type: "audio/webm",
      delete_after_months: 1
    })
  end

  test "moves legacy files to a random key and removes the old object" do
    qr_code = legacy_recording()
    test_pid = self()
    old_path = "audio/recording/#{qr_code.id}.webm"

    Qrstorage.Services.ObjectStorage.ObjectStorageServiceMock
    |> expect(:get_object, fn _bucket, path ->
      assert path == old_path
      {:ok, %{status_code: 200, body: "encrypted"}}
    end)
    |> expect(:put_object, fn _bucket, path, body, _opts ->
      send(test_pid, {:new_path, path})
      assert body == "encrypted"
      {:ok, %{status_code: 200}}
    end)
    |> expect(:delete_all_objects, fn _bucket, paths ->
      assert paths == [old_path]
      {:ok, [%{body: "ok"}]}
    end)

    assert %{migrated: 1, failed: 0} = AudioStorageKeyBackfill.run()

    key = Repo.get!(QrCode, qr_code.id).audio_storage_key
    assert key != nil and key != qr_code.id
    assert_received {:new_path, new_path}
    assert new_path == "audio/recording/#{key}.webm"
  end

  test "keeps legacy key and reports failure when the old object cannot be loaded" do
    qr_code = legacy_recording()

    Qrstorage.Services.ObjectStorage.ObjectStorageServiceMock
    |> expect(:get_object, fn _bucket, _path -> {:ok, %{status_code: 404, body: ""}} end)

    assert %{migrated: 0, failed: 1} = AudioStorageKeyBackfill.run()
    assert Repo.get!(QrCode, qr_code.id).audio_storage_key == nil
  end

  test "ignores old audio codes whose file is still stored in the database" do
    qr_code =
      Repo.insert!(%QrCode{
        text: "a",
        content_type: :audio,
        tts: true,
        dots_type: :dots,
        delete_after_months: 1,
        audio_file: "file from database"
      })

    # no object storage calls expected
    assert %{migrated: 0, failed: 0} = AudioStorageKeyBackfill.run()
    assert Repo.get!(QrCode, qr_code.id).audio_storage_key == nil
  end

  test "is a no-op when all codes have a key" do
    assert %{migrated: 0, failed: 0} = AudioStorageKeyBackfill.run()
  end
end
