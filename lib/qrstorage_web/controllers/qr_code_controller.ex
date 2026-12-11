defmodule QrstorageWeb.QrCodeController do
  use QrstorageWeb, :controller

  alias Qrstorage.QrCodes
  alias Qrstorage.QrCodes.QrCode
  alias Qrstorage.Repo
  alias Qrstorage.Services.StorageService
  alias QrstorageWeb.AudioToken

  require Logger

  def audio_file(conn, %{"id" => id} = params) do
    if audio_access_allowed?(conn, id, params["t"]) do
      serve_audio_file(conn, id)
    else
      send_resp(conn, 403, "forbidden")
    end
  end

  # the signed token is the real protection; the Sec-Fetch-* headers additionally block casual direct navigation.
  # missing headers (older browsers, non-browser clients) fall back to token-only.
  defp audio_access_allowed?(conn, id, token) do
    AudioToken.verify(conn, token, id) == :ok &&
      header_allowed?(conn, "sec-fetch-dest", ["audio", "empty", "document"]) &&
      header_allowed?(conn, "sec-fetch-site", ["same-origin"])
  end

  defp header_allowed?(conn, header, allowed) do
    case get_req_header(conn, header) do
      [] -> true
      [value | _] -> value in allowed
    end
  end

  defp serve_audio_file(conn, id) do
    qr_code = Repo.get!(QrCode, id)

    cond do
      qr_code.content_type == :recording ->
        send_file(conn, qr_code)

      qr_code.content_type == :audio && qr_code.audio_file != nil ->
        # old qr_codes will have the file stored in the database, so the field is populated. newer codes will need to access the object storage:
        conn
        |> put_resp_content_type("audio/mp3", nil)
        |> send_resp(200, qr_code.audio_file)

      qr_code.content_type == :audio && qr_code.tts ->
        send_file(conn, qr_code)

      true ->
        conn
        |> send_resp(404, "qr code type does not have an audio file")
    end
  end

  def new(conn, _params) do
    changeset = QrCodes.change_qr_code(%QrCode{})
    render(conn, "new.html", changeset: changeset)
  end

  def create(conn, %{"qr_code" => qr_code_params}) do
    case Qrstorage.Services.QrCodeService.create_qr_code(qr_code_params) do
      {:ok, qr_code} ->
        conn
        |> redirect(to: Routes.qr_code_path(conn, :download, qr_code))

      {:error, %Ecto.Changeset{} = changeset, error_message} ->
        conn = put_flash(conn, :error, error_message)
        render(conn, "new.html", changeset: changeset)

      {:error, %Ecto.Changeset{} = changeset} ->
        render(conn, "new.html", changeset: changeset)
    end
  end

  def show(conn, %{"id" => id}) do
    qr_code = QrCodes.get_qr_code!(id)

    if qr_code.content_type == :link do
      # we don't want to redirect to external links:
      redirect(conn, to: "/")
    else
      # update timestamp - every time we show the code, we want the last accessed date to be updated:
      QrCodes.update_last_accessed_at(qr_code)

      render(conn, "show.html", qr_code: qr_code)
    end
  end

  def preview(conn, %{"id" => id}) do
    qr_code = QrCodes.get_qr_code!(id)

    if qr_code.content_type == :link do
      # we don't want to redirect to links:
      redirect(conn, to: "/")
    else
      render(conn, "preview.html", qr_code: qr_code)
    end
  end

  def download(conn, %{"id" => id}) do
    qr_code = QrCodes.get_qr_code!(id)
    render(conn, "download.html", qr_code: qr_code)
  end

  def admin(conn, %{"admin_url_id" => admin_url_id}) do
    qr_code = QrCodes.get_qr_code_by_admin_url_id!(admin_url_id)
    render(conn, "admin.html", qr_code: qr_code)
  end

  def delete(conn, %{"admin_url_id" => admin_url_id}) do
    QrCodes.get_qr_code_by_admin_url_id!(admin_url_id)
    |> QrCodes.delete_qr_code()

    conn
    |> put_flash(:info, gettext("Successfully deleted QR code."))
    |> redirect(to: "/")
  end

  defp send_file(conn, qr_code) do
    case StorageService.get_file_by_type(QrCode.storage_key(qr_code), qr_code.audio_file_type, qr_code.content_type) do
      {:ok, audio_file} ->
        audio_file_type =
          case qr_code.audio_file_type do
            "audio/webm" -> "audio/webm"
            _ -> "audio/mp3"
          end

        conn
        |> put_resp_content_type(audio_file_type, nil)
        |> send_resp(200, audio_file)

      {:error, error_message} ->
        Logger.error(error_message)

        conn
        |> send_resp(404, "Error while retrieving file")
    end
  end
end
