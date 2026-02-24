defmodule ThinkfastWeb.PageController do
  use ThinkfastWeb, :controller

  def home(conn, _params) do
    render(conn, :home)
  end
end
