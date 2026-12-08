# frozen_string_literal: true

require File.expand_path('../../test_helper', __FILE__)

# The admin menu draws its glyph from the icon-<name> class. A bare 'icon' class
# renders the slot with no picture, which is what made both Sensei entries look
# unlabelled. This guards the menu registration itself, where the class is
# declared, because a rendered-page test would also pass for a core glyph.
class SenseiAdminMenuTest < ActiveSupport::TestCase
  def menu_item(name)
    Redmine::MenuManager.items(:admin_menu).detect { |item| item.name == name }
  end

  def test_both_entries_carry_a_named_icon_class
    %i[sensei_rules sensei_skills].each do |name|
      item = menu_item(name)
      refute_nil item, "#{name} must be in the admin menu"

      klass = item.html_options[:class].to_s
      assert_includes klass, 'icon', "#{name} needs the base icon class"
      refute_equal 'icon', klass, "#{name} needs a named icon class, not the bare 'icon'"
      assert_match_icon_class(name, klass)
    end
  end

  # Redmine resolves a plugin menu icon against the plugin's own sprite, so every
  # icon our menus declare has to exist in assets/images/icons.svg or the page
  # asks for a file that is not there.
  def test_the_plugin_sprite_defines_every_menu_icon
    plugin_sprite = File.join(File.dirname(__FILE__), '..', '..', 'assets', 'images', 'icons.svg')
    sprite = File.read(plugin_sprite)

    %i[sensei_rules sensei_skills sensei_mcp_servers].each do |name|
      icon = menu_item(name).icon.to_s
      refute_empty icon, "#{name} must declare :icon"
      assert_includes sprite, "id=\"icon--#{icon}\"",
                      "#{name} points at icon-#{icon}, which the plugin sprite does not define"
    end
  end

  def test_the_named_icon_exists_in_the_sprite
    sprite = File.read(Rails.root.join('app', 'assets', 'images', 'icons.svg'))

    %i[sensei_rules sensei_skills].each do |name|
      icon = menu_item(name).icon.to_s
      refute_empty icon, "#{name} must declare :icon"
      assert_includes sprite, "id=\"icon--#{icon}\"",
                      "#{name} points at icon-#{icon}, which the sprite does not define"
    end
  end

  private

  # Character comparison instead of a regular expression, per the project rule.
  def assert_match_icon_class(name, klass)
    expected = "icon-#{menu_item(name).icon}"
    assert_includes klass.split(' '), expected,
                    "#{name} must carry #{expected} to match its :icon"
  end
end
