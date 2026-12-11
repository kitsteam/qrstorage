defmodule Qrstorage.Services.StorageService do
  alias Qrstorage.QrCodes.QrCode
  alias Qrstorage.Services.ObjectStorage.ObjectStorageService
  alias Qrstorage.Services.Vault
  require Logger

  # The first argument of the get/store functions is the storage key (see QrCode.storage_key/1), not the qr code id.
  def get_file_by_type(key, audio_file_type, :recording) do
    get_recording(key, audio_file_type)
  end

  def get_file_by_type(key, audio_file_type, :audio) do
    get_tts(key, audio_file_type)
  end

  @doc "Generates a random storage key that has no relation to the qr code id."
  def generate_storage_key, do: Ecto.UUID.generate()

  @doc "Bucket path for a qr code's audio file of the given type (\"recording\" or \"tts\")."
  def object_path(%QrCode{} = qr_code, type) do
    bucket_path(audio_filename(QrCode.storage_key(qr_code), qr_code.audio_file_type), type)
  end

  # methods for recordings:
  def get_recording(key, audio_file_type) do
    get_file(audio_filename(key, audio_file_type), "recording")
  end

  def store_recording(key, audio_file, audio_file_type) when audio_file_type == "audio/webm" do
    store_file(audio_filename(key, audio_file_type), audio_file, "recording", audio_file_type)
  end

  def store_recording(_key, _audio_file, _audio_file_type),
    do: {:error, "Audio file type for recording is not webm"}

  def delete_recordings(qr_codes) do
    delete_audio_files(qr_codes, "recording")
  end

  # methods for tts:
  def get_tts(key, audio_file_type) do
    get_file(audio_filename(key, audio_file_type), "tts")
  end

  def store_tts(key, audio_file, audio_file_type) when audio_file_type == "audio/mp3" do
    store_file(audio_filename(key, audio_file_type), audio_file, "tts", audio_file_type)
  end

  def store_tts(_key, _audio_file, _audio_file_type),
    do: {:error, "Audio file type for TTS is not mp3"}

  def delete_tts(qr_codes) do
    delete_audio_files(qr_codes, "tts")
  end

  @doc """
  Lists all objects below the audio prefix (recordings and tts files).
  """
  def list_audio_objects do
    ObjectStorageService.list_objects(bucket_name(), "audio/")
  end

  defp get_file(filename, type) do
    case ObjectStorageService.get_object(bucket_name(), bucket_path(filename, type)) do
      {:ok, response} ->
        case response.status_code do
          200 ->
            case Vault.decrypt(response.body) do
              {:ok, decrypted_file} -> {:ok, decrypted_file}
              {:error, _error_message} -> {:error, "Issue while decrypting file"}
            end

          _ ->
            Logger.error(
              "Issue while loading file. Response code: #{response.status_code} Response Body: #{response.body}"
            )

            {:error, "Issue while loading file."}
        end

      {:error, {error_type, http_status_code, response}} ->
        Logger.error(
          "Issue while loading file. Error type: #{error_type} Response code: #{http_status_code} Response Body: #{response.body}"
        )

        {:error, "Issue while loading file."}
    end
  end

  defp store_file(filename, file, qr_code_content_type, content_type) do
    case Vault.encrypt(file) do
      {:ok, encrypted_file} -> store_encrypted_file(filename, encrypted_file, qr_code_content_type, content_type)
      {:error, _error_message} -> {:error, "Issue while encrypting file"}
    end
  end

  defp store_encrypted_file(filename, encrypted_file, qr_code_content_type, content_type) do
    case ObjectStorageService.put_object(bucket_name(), bucket_path(filename, qr_code_content_type), encrypted_file, %{
           meta: %{"qr-code-content-type" => qr_code_content_type},
           content_type: content_type
         }) do
      {:ok, _} ->
        {:ok}

      {:error, {error_type, http_status_code, response}} ->
        Logger.error(
          "Error storing file in bucket: #{filename} Type: #{qr_code_content_type}. Error type: #{error_type} Response code: #{http_status_code} Response Body: #{response.body}"
        )

        {:error, "Issue while storing file."}
    end
  end

  defp delete_audio_files(qr_codes, path) do
    files_to_delete =
      Enum.map(qr_codes, fn qr_code -> object_path(qr_code, path) end)

    # If this request fails, we currently need to manually delete the old files. We could also implement a lifecyle policy, so that this cleanup happens automatically:
    case ObjectStorageService.delete_all_objects(bucket_name(), files_to_delete) do
      {:ok, []} ->
        # this can happen when the files_to_delete is empty. We'll catch this earlier as well to save us a request.
        {:ok}

      {:ok, [response]} ->
        Logger.info("Success while deleting files.")
        Logger.debug("Deleted files: #{response.body}")
        {:ok}

      {:error, {error_type, http_status_code, response}} ->
        Logger.error("Error type: #{error_type} Response code: #{http_status_code} Response Body: #{response.body}")
        {:error, "Files not deleted"}
    end
  end

  defp audio_filename(key, audio_file_type) do
    case audio_file_type do
      "audio/webm" -> key <> ".webm"
      # default to mp3
      _ -> key <> ".mp3"
    end
  end

  defp bucket_name do
    System.fetch_env!("OBJECT_STORAGE_BUCKET")
  end

  defp bucket_path(filename, type) do
    "audio/#{type}/#{filename}"
  end
end
