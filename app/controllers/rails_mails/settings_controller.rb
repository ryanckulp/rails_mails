module RailsMails
  class SettingsController < ApplicationController
    def show
      @rows = RailsMails.config.to_display
    end
  end
end
