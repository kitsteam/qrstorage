defmodule Qrstorage.Services.StorageAuditTest do
  use Qrstorage.DataCase
  use Qrstorage.StorageCase

  alias Qrstorage.Services.StorageAudit

  defp mock_listing(objects) do
    Qrstorage.Services.ObjectStorage.ObjectStorageServiceMock
    |> expect(:list_objects, fn _bucket, "audio/" -> {:ok, objects} end)
  end

  setup do
    System.put_env("OBJECT_STORAGE_BUCKET", "bucket")
    :ok
  end

  test "reports files without qr code, with wrong type, unrecognized keys" do
    tts = qr_code_fixture(%{content_type: "audio", language: "de", voice: "female", text: "hi"})
    orphan_id = Ecto.UUID.generate()

    mock_listing([
      "audio/tts/#{tts.id}.mp3",
      "audio/recording/#{tts.id}.webm",
      "audio/recording/#{orphan_id}.webm",
      "audio/garbage.txt"
    ])

    assert {:ok, report} = StorageAudit.find_orphans()
    assert report.checked == 3
    assert report.unrecognized == ["audio/garbage.txt"]
    assert report.orphans == Enum.sort(["audio/recording/#{tts.id}.webm", "audio/recording/#{orphan_id}.webm"])
  end

  test "returns no orphans when everything matches" do
    tts = qr_code_fixture(%{content_type: "audio", language: "de", voice: "female", text: "hi"})
    mock_listing(["audio/tts/#{tts.id}.mp3"])

    assert {:ok, %{orphans: [], checked: 1}} = StorageAudit.find_orphans()
  end

  test "passes on storage errors" do
    Qrstorage.Services.ObjectStorage.ObjectStorageServiceMock
    |> expect(:list_objects, fn _, _ -> {:error, :boom} end)

    assert {:error, :boom} = StorageAudit.find_orphans()
  end
end
